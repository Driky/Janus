defmodule Janus.Client.GeneratorTest do
  # Not async: every run writes its supplemental description into the same
  # folder of _build.
  use ExUnit.Case, async: false

  alias Janus.Client.Generator

  # oapi_generator logs each file it reads at debug level.
  @moduletag :capture_log
  @moduletag :tmp_dir

  @base_module GeneratedClient
  @schemas_ref "#/components/schemas/"

  describe "run/1" do
    test "writes a module for every component schema, referenced by an operation or not",
         context do
      expected_files = [
        "operations.ex",
        "pong.ex",
        "shout.ex",
        "utterance.ex",
        "whisper.ex"
      ]

      files = generate!(context, spec())

      assert Map.keys(files) == expected_files
    end

    test "writes the union of a discriminated oneOf, with its variants and their mapping",
         context do
      expected_union = """
      defmodule GeneratedClient.Utterance do
        @moduledoc \"""
        Provides the type of a Utterance: one of its variants, told apart by their `kind`
        \"""

        @type t :: GeneratedClient.Shout.t() | GeneratedClient.Whisper.t()

        @doc false
        @spec __discriminator__() :: String.t()
        def __discriminator__, do: "kind"

        @doc false
        @spec __variants__() :: %{String.t() => module()}
        def __variants__, do: %{"Shout" => GeneratedClient.Shout, "Whisper" => GeneratedClient.Whisper}
      end
      """

      files = generate!(context, spec())

      assert files["utterance.ex"] == expected_union
    end

    # The decoder reads __fields__/1, so a nullable field's type there must
    # take null, as its typespec does.
    test "types a nullable field as the union of its type and null in __fields__/1", context do
      expected_field = ~s(heard_on: {:union, [{:string, "date"}, :null]})

      nullable_spec =
        put_in(spec(), ["components", "schemas", "Pong", "properties", "heard_on"], %{
          "type" => "string",
          "format" => "date",
          "nullable" => true
        })

      files = generate!(context, nullable_spec)

      assert files["pong.ex"] =~ expected_field
    end

    # The synthetic operations that reach the unreferenced schemas are a
    # means of generation only: neither they nor their module are written.
    test "writes no synthetic operation or module", context do
      synthetic_markers = ["janus-client-generator", inspect(Generator.synthetic_module())]

      files = generate!(context, spec())

      leaks =
        for {file, source} <- files,
            marker <- synthetic_markers,
            source =~ marker,
            do: {file, marker}

      assert leaks == []
    end

    test "generates the operations of a spec without component schemas", context do
      expected_files = ["operations.ex"]

      spec =
        %{spec() | "components" => %{}}
        |> put_in(["paths", "/api/ping", "get", "responses"], %{
          "204" => %{"description" => "Pong"}
        })

      files = generate!(context, spec)

      assert Map.keys(files) == expected_files
    end

    # The renderer never writes the module the synthetic operations are
    # filed under, so anything else filed there would vanish from the client.
    test "fails when a component schema would go into the synthetic operations' module",
         context do
      reserved_name = inspect(Generator.synthetic_module())

      expected_message =
        "#{reserved_name} is reserved for the synthetic operations of Janus.Client.Generator, " <>
          "yet the spec puts the schema #{reserved_name}.t() into it"

      spec =
        put_in(spec(), ["components", "schemas", reserved_name], %{
          "type" => "object",
          "properties" => %{"loud" => %{"type" => "boolean"}}
        })

      assert_raise RuntimeError, expected_message, fn -> generate!(context, spec) end
    end

    test "fails when a real operation would go into the synthetic operations' module",
         context do
      reserved_name = inspect(Generator.synthetic_module())

      expected_message =
        "#{reserved_name} is reserved for the synthetic operations of Janus.Client.Generator, " <>
          "yet the spec puts the operation GET /api/ping into it"

      spec = put_in(spec(), ["paths", "/api/ping", "get", "tags"], [reserved_name])

      assert_raise RuntimeError, expected_message, fn -> generate!(context, spec) end
    end

    test "writes the same files on every run of the same spec", context do
      first_run = generate!(context, spec(), "first")
      second_run = generate!(context, spec(), "second")

      assert first_run == second_run
    end

    # As when `mix generate` runs again: the union the first run wrote is no
    # clash.
    test "runs again into the folder of a previous run", context do
      output_name = "out"

      first_run = generate!(context, spec(), output_name)
      second_run = generate!(context, spec(), output_name)

      assert second_run == first_run
    end

    # The failing spec adds a variant, Murmur, that oapi_generator writes
    # before the union's check fails.
    test "leaves the output folder as it was when generation fails", context do
      output_name = "out"
      failing_spec = mapping_change(spec(), :add_to_mapping)

      previous_run = generate!(context, spec(), output_name)
      assert_raise RuntimeError, fn -> generate!(context, failing_spec, output_name) end

      assert read_output!(context, output_name) == previous_run
    end

    # OpenAPI 3.0 lets a mapping value be a schema's name instead of a
    # reference to it.
    test "reads a bare schema name in the mapping as that component schema", context do
      bare_name = "Whisper"

      spec_with_bare_name =
        put_in(spec(), union_path(["discriminator", "mapping", bare_name]), bare_name)

      with_reference = generate!(context, spec(), "with_reference")
      with_bare_name = generate!(context, spec_with_bare_name, "with_bare_name")

      assert with_bare_name["utterance.ex"] == with_reference["utterance.ex"]
    end

    test "fails naming the union when its discriminator has no mapping", context do
      expected_message =
        "Utterance: its discriminator needs a mapping for the client to be generated"

      spec = update_in(spec(), union_path(["discriminator"]), &Map.delete(&1, "mapping"))

      assert_raise RuntimeError, expected_message, fn -> generate!(context, spec) end
    end

    test "fails naming the union when its mapping points into another document", context do
      external_target = "other.json#/components/schemas/Shout"

      expected_message =
        "Utterance: its discriminator maps to #{external_target}, not to a component schema"

      spec = put_in(spec(), union_path(["discriminator", "mapping", "Shout"]), external_target)

      assert_raise RuntimeError, expected_message, fn -> generate!(context, spec) end
    end

    test "fails naming the union when its mapping names a schema that does not exist", context do
      misspelled = "Whispr"

      expected_message =
        "Utterance: its discriminator maps to #{misspelled}, which does not exist"

      spec =
        put_in(
          spec(),
          union_path(["discriminator", "mapping", "Whisper"]),
          @schemas_ref <> misspelled
        )

      assert_raise RuntimeError, expected_message, fn -> generate!(context, spec) end
    end

    test "fails naming the union when a variant is not an object schema", context do
      expected_message =
        "Utterance: its discriminator maps to Name, which is not an object schema"

      spec =
        spec()
        |> put_in(["components", "schemas", "Name"], %{"type" => "string"})
        |> put_in(union_path(["discriminator", "mapping", "Name"]), @schemas_ref <> "Name")
        |> update_in(union_path(["oneOf"]), &(&1 ++ [%{"$ref" => @schemas_ref <> "Name"}]))

      assert_raise RuntimeError, expected_message, fn -> generate!(context, spec) end
    end

    # A variant left out of the mapping would be unknown to the client, which
    # skips an unknown type: the domain event would be lost without a word.
    for {label, change, expected_message} <- [
          {"leaves out a member of its oneOf", :drop_from_mapping,
           "Utterance: its oneOf and its discriminator mapping name different schemas " <>
             "(only in the oneOf: Whisper; only in the mapping: none)"},
          {"names a schema its oneOf does not", :add_to_mapping,
           "Utterance: its oneOf and its discriminator mapping name different schemas " <>
             "(only in the oneOf: none; only in the mapping: Murmur)"}
        ] do
      test "fails naming the union when its mapping #{label}", context do
        expected_message = unquote(expected_message)
        spec = mapping_change(spec(), unquote(change))

        assert_raise RuntimeError, expected_message, fn -> generate!(context, spec) end
      end
    end

    test "fails naming the union when a variant does not fix the discriminator to its value",
         context do
      expected_message = ~s(Utterance: the variant mapped from "Whisper" does not fix kind to it)

      spec =
        put_in(spec(), variant_path("Whisper", ["properties", "kind"]), %{"type" => "string"})

      assert_raise RuntimeError, expected_message, fn -> generate!(context, spec) end
    end

    # OpenAPI requires the discriminator property to be required: a variant
    # without it could not be told apart.
    test "fails naming the union when a variant does not require the discriminator", context do
      expected_message = ~s(Utterance: the variant mapped from "Whisper" does not require kind)
      spec = put_in(spec(), variant_path("Whisper", ["required"]), ["words"])

      assert_raise RuntimeError, expected_message, fn -> generate!(context, spec) end
    end

    # oapi_generator writes a component named like the union, apart from its
    # case, into the file the union's module would go to.
    test "fails naming the union when its file is already written", context do
      clashing_name = "utterance"
      expected_message = ~r/^Utterance: .*utterance\.ex already exists$/

      spec =
        put_in(spec(), ["components", "schemas", clashing_name], %{
          "type" => "object",
          "properties" => %{"loud" => %{"type" => "boolean"}}
        })

      assert_raise RuntimeError, expected_message, fn -> generate!(context, spec) end
    end

    # A profile is typed by hand on the command line: `mix client.gen PROFILE`.
    test "fails naming a profile that is not configured, and where profiles are" do
      misspelled_profile = "defualt"

      expected_message =
        "Profile #{misspelled_profile} not found under :oapi_generator in config/config.exs"

      assert_raise RuntimeError, expected_message, fn -> Generator.run(misspelled_profile) end
    end

    # The renderer refuses a schema in the synthetic operations' module, so
    # the run fails inside oapi_generator, while the supplement is in use.
    test "removes its supplemental description when generation fails", context do
      supplement_dir = Path.join(Mix.Project.build_path(), "client_generator")
      reserved_name = inspect(Generator.synthetic_module())

      spec =
        put_in(spec(), ["components", "schemas", reserved_name], %{
          "type" => "object",
          "properties" => %{"loud" => %{"type" => "boolean"}}
        })

      assert_raise RuntimeError, fn -> generate!(context, spec) end
      refute File.exists?(supplement_dir)
    end
  end

  # Runs the generator on `spec`, written to the test's tmp_dir, with a
  # configuration profile of its own named after the test, and returns the
  # files it wrote under `output_name`, by path relative to the output
  # folder.
  defp generate!(%{test: profile, tmp_dir: tmp_dir} = context, spec, output_name \\ "out") do
    spec_file = Path.join(tmp_dir, "openapi.json")
    output_dir = Path.join(tmp_dir, output_name)
    File.write!(spec_file, JSON.encode!(spec))

    Application.put_env(:oapi_generator, profile,
      reader: [file: spec_file],
      processor: Janus.Client.Generator.Processor,
      renderer: Janus.Client.Generator.Renderer,
      output: [base_module: @base_module, location: output_dir]
    )

    try do
      :ok = Generator.run(Atom.to_string(profile))
    after
      Application.delete_env(:oapi_generator, profile)
    end

    read_output!(context, output_name)
  end

  # The files in the output folder `output_name`, by path relative to it.
  defp read_output!(%{tmp_dir: tmp_dir}, output_name) do
    output_dir = Path.join(tmp_dir, output_name)

    for file <- output_dir |> File.ls!() |> Enum.sort(), into: %{} do
      {file, File.read!(Path.join(output_dir, file))}
    end
  end

  # A spec with one operation, answering Pong, and a union, Utterance, of two
  # variants, Shout and Whisper, told apart by `kind`, that no operation
  # references.
  defp spec do
    %{
      "openapi" => "3.0.0",
      "info" => %{"title" => "Generator test", "version" => "1"},
      "paths" => %{
        "/api/ping" => %{
          "get" => %{
            "operationId" => "ping",
            "responses" => %{
              "200" => %{
                "description" => "Pong",
                "content" => %{"application/json" => %{"schema" => ref("Pong")}}
              }
            }
          }
        }
      },
      "components" => %{
        "schemas" => %{
          "Pong" => %{
            "type" => "object",
            "required" => ["message"],
            "properties" => %{"message" => %{"type" => "string"}}
          },
          "Utterance" => %{
            "type" => "object",
            "oneOf" => [ref("Shout"), ref("Whisper")],
            "discriminator" => %{
              "propertyName" => "kind",
              "mapping" => %{
                "Shout" => @schemas_ref <> "Shout",
                "Whisper" => @schemas_ref <> "Whisper"
              }
            }
          },
          "Shout" => variant("Shout"),
          "Whisper" => variant("Whisper")
        }
      }
    }
  end

  defp variant(kind) do
    %{
      "type" => "object",
      "required" => ["kind", "words"],
      "properties" => %{
        "kind" => %{"type" => "string", "enum" => [kind]},
        "words" => %{"type" => "string"}
      }
    }
  end

  defp mapping_change(spec, :drop_from_mapping),
    do: update_in(spec, union_path(["discriminator", "mapping"]), &Map.delete(&1, "Whisper"))

  defp mapping_change(spec, :add_to_mapping) do
    spec
    |> put_in(["components", "schemas", "Murmur"], variant("Murmur"))
    |> put_in(union_path(["discriminator", "mapping", "Murmur"]), @schemas_ref <> "Murmur")
  end

  defp ref(name), do: %{"$ref" => @schemas_ref <> name}

  defp union_path(path), do: ["components", "schemas", "Utterance" | path]

  defp variant_path(name, path), do: ["components", "schemas", name | path]
end
