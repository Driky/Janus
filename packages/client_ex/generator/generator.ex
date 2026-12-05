defmodule Janus.Client.Generator do
  @moduledoc """
  Generates the client from `api/openapi.json` with oapi_generator, so that
  every schema in `components.schemas` gets its module, including the ones
  no operation references, such as the domain events.

  oapi_generator 0.4.0 works "operation first": it only processes schemas an
  operation reaches. To reach the others, `run/1` writes a supplemental
  description (oapi_generator's documented way to fill the gaps of a
  description, see `OpenAPI.Reader`) with one synthetic operation per
  component schema, each answering that schema, and passes it to
  `OpenAPI.run/2` beside the spec. The synthetic operations live under a
  reserved path prefix; `Janus.Client.Generator.Processor` files them under
  `synthetic_module/0`, and `Janus.Client.Generator.Renderer` never writes
  that module, so none of them appears in the generated code. The
  supplemental file lives in `_build` for the run only, and the committed
  spec is never touched.

  It lives outside `lib/` because it uses oapi_generator, a dev-only
  dependency, like the renderer.
  """

  # Every real path is under /api (the server's tests require it), so this
  # prefix cannot collide with one.
  @synthetic_path_prefix "/janus-client-generator/components/"

  @doc """
  The module, relative to the base module, that the synthetic operations
  are filed under, and that is never written.
  """
  @spec synthetic_module() :: module()
  def synthetic_module, do: SyntheticOperations

  @doc "Whether `path` is the path of a synthetic operation."
  @spec synthetic_path?(String.t()) :: boolean()
  def synthetic_path?(path), do: String.starts_with?(path, @synthetic_path_prefix)

  @doc """
  Generates the client with the configuration `profile` (the name of a
  profile under `:oapi_generator` in `config/config.exs`), into the
  profile's `output.location`, and returns oapi_generator's final state.
  """
  @spec run(String.t()) :: OpenAPI.State.t()
  def run(profile) do
    spec_file = profile |> config() |> get_in([:reader, :file]) |> Path.expand()
    spec = spec_file |> File.read!() |> JSON.decode!()

    supplement_dir = Path.join(Mix.Project.build_path(), "client_generator")
    supplement_file = Path.join(supplement_dir, "synthetic_operations.json")
    # The reader resolves a reference relative to the file that holds it.
    spec_ref = Path.relative_to(spec_file, supplement_dir, force: true)

    File.mkdir_p!(supplement_dir)

    try do
      File.write!(supplement_file, spec |> supplement(spec_ref) |> JSON.encode!())
      OpenAPI.run(profile, [supplement_file])
    after
      File.rm_rf!(supplement_dir)
    end
  end

  # A description holding one synthetic operation per component schema of
  # `spec`, each answering that schema by reference into `spec_ref`.
  defp supplement(spec, spec_ref) do
    paths =
      for name <- spec |> get_in(["components", "schemas"]) |> Map.keys(), into: %{} do
        {@synthetic_path_prefix <> name, %{"get" => synthetic_operation(name, spec_ref)}}
      end

    # An empty `components`, because oapi_generator 0.4.0 fails to merge a
    # root document that has none (its fallback in
    # OpenAPI.Spec.decode_components/2 returns a nested tuple).
    %{
      "openapi" => spec["openapi"],
      "info" => spec["info"],
      "paths" => paths,
      "components" => %{}
    }
  end

  defp synthetic_operation(name, spec_ref) do
    schema = %{"$ref" => "#{spec_ref}#/components/schemas/#{name}"}

    %{
      "operationId" => name,
      "responses" => %{
        "200" => %{
          "description" => "Reaches the #{name} schema",
          "content" => %{"application/json" => %{"schema" => schema}}
        }
      }
    }
  end

  defp config(profile) do
    Application.fetch_env!(:oapi_generator, String.to_existing_atom(profile))
  end
end
