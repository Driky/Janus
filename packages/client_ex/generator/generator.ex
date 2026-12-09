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

  A run writes everything into a staging folder in `_build`, then replaces
  the profile's output folder with it, whole, only once oapi_generator and
  every check below have succeeded: a failed run leaves the output folder
  as it was, and a schema or operation removed from the spec leaves no
  stale module behind.

  oapi_generator writes no module for a `oneOf` schema: it types it as the
  union of its variants wherever it is used. For each component schema with
  a `oneOf` and a `discriminator`, such as `DomainEvent`, `run/1` then
  writes one module beside the others, named after the schema, holding:

    * `@type t`, the union of the variants' `t()` types;
    * `__discriminator__/0`, the name of the property that tells them apart;
    * `__variants__/0`, the map from each discriminator value to the module
      of its variant, read from the discriminator's `mapping`, whose values
      are references to component schemas or, as OpenAPI 3.0 allows, their
      bare names.

  Each variant's module is the one oapi_generator wrote for the schema the
  mapping names, found through that schema's synthetic operation. The run
  fails when a mapping is missing or names something other than a
  component schema, when the mapping and the `oneOf` name different
  schemas, or when a variant does not require the discriminator property or
  does not fix it to its mapping value, so the module cannot drift from the
  spec.

  It lives outside `lib/` because it uses oapi_generator, a dev and test
  dependency, like the renderer.
  """

  alias OpenAPI.Processor.Naming
  alias OpenAPI.Processor.Operation
  alias OpenAPI.Processor.Schema
  alias OpenAPI.Processor.Schema.Field
  alias OpenAPI.Spec.Schema, as: SchemaSpec
  alias OpenAPI.Spec.Schema.Discriminator

  # Every real path is under /api (the server's tests require it), so this
  # prefix cannot collide with one.
  @synthetic_path_prefix "/janus-client-generator/components/"

  # The profile oapi_generator runs under, set for the run only: the
  # caller's profile with the staging folder as its output location.
  @staging_profile :janus_client_generator_staging

  @doc """
  The module, relative to the base module, that the synthetic operations
  are filed under, and that is never written.
  """
  @spec synthetic_module() :: SyntheticOperations
  def synthetic_module, do: SyntheticOperations

  @doc "Whether `path` is the path of a synthetic operation."
  @spec synthetic_path?(String.t()) :: boolean()
  def synthetic_path?(path), do: String.starts_with?(path, @synthetic_path_prefix)

  @doc """
  Generates the client with the configuration `profile` (the name of a
  profile under `:oapi_generator` in `config/config.exs`) and replaces the
  profile's `output.location` with it, whole.

  Everything is first written into a staging folder in `_build`, which
  replaces the output folder only once every check has passed, so a failed
  run leaves the output folder as it was.
  """
  @spec run(String.t()) :: :ok
  def run(profile) do
    config = config(profile)
    spec_file = config |> get_in([:reader, :file]) |> Path.expand()
    spec = spec_file |> File.read!() |> JSON.decode!()
    output = Keyword.fetch!(config, :output)

    work_dir = Path.join(Mix.Project.build_path(), "client_generator")
    supplement_file = Path.join(work_dir, "synthetic_operations.json")
    staging_dir = Path.join(work_dir, "output")
    staging_config = put_in(config, [:output, :location], staging_dir)
    # The reader resolves a reference relative to the file that holds it.
    spec_ref = Path.relative_to(spec_file, work_dir, force: true)

    # A run killed half way leaves its folder behind.
    _removed = File.rm_rf!(work_dir)
    File.mkdir_p!(staging_dir)

    try do
      File.write!(supplement_file, spec |> supplement(spec_ref) |> JSON.encode!())
      state = run_staged(staging_config, supplement_file)
      _written = write_unions(state, staging_config[:output])
      replace!(output[:location], staging_dir, work_dir)
    after
      File.rm_rf!(work_dir)
    end
  end

  # Runs oapi_generator with `config`, whose output goes to the staging
  # folder, under a profile of its own for the run: oapi_generator reads its
  # settings from the application environment only.
  defp run_staged(config, supplement_file) do
    Application.put_env(:oapi_generator, @staging_profile, config)

    try do
      OpenAPI.run(Atom.to_string(@staging_profile), [supplement_file])
    after
      Application.delete_env(:oapi_generator, @staging_profile)
    end
  end

  # Moves the previous output folder, if any, aside into `work_dir`, then
  # the staging folder into its place. Both renames go between the same two
  # folders' file systems, so once the first has succeeded the second
  # cannot fail for crossing one.
  defp replace!(location, staging_dir, work_dir) do
    if File.exists?(location),
      do: File.rename!(location, Path.join(work_dir, "previous")),
      else: File.mkdir_p!(Path.dirname(location))

    File.rename!(staging_dir, location)
  end

  # A description holding one synthetic operation per component schema of
  # `spec`, each answering that schema by reference into `spec_ref`.
  defp supplement(spec, spec_ref) do
    paths =
      for name <- spec |> get_in(["components", "schemas"]) |> component_names(), into: %{} do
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

  # A spec without component schemas has nothing for the supplement to reach.
  defp component_names(nil), do: []
  defp component_names(schemas), do: Map.keys(schemas)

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

  defp write_unions(state, output) do
    %OpenAPI.State{files: files, operations: operations, schemas: schemas, spec: spec} = state
    rendered = MapSet.new(files, & &1.location)

    context = %{
      components: spec.components.schemas,
      schemas_by_component: schemas_by_component(operations, schemas),
      base_module: output[:base_module]
    }

    for {name,
         %SchemaSpec{one_of: [_ | _] = one_of, discriminator: %Discriminator{} = discriminator}} <-
          spec.components.schemas do
      variants = variants(name, discriminator, one_of, context)
      write_union(name, discriminator.property_name, variants, output, rendered)
    end
  end

  # The processed schema of every component a synthetic operation reaches,
  # by component name. A `oneOf` component is typed as a union rather than
  # processed into a schema of its own, so it is left out.
  defp schemas_by_component(operations, schemas) do
    synthetic_module = synthetic_module()

    for %Operation{module_name: ^synthetic_module, request_path: path, responses: responses} <-
          operations,
        [{200, %{"application/json" => ref}}] = responses,
        is_reference(ref),
        into: %{} do
      {String.replace_prefix(path, @synthetic_path_prefix, ""), Map.fetch!(schemas, ref)}
    end
  end

  # The variants of the union `name`, as {discriminator value, module} pairs
  # sorted by value. `context` holds the spec's component schemas, the
  # processed schema of each, by name, and the base module.
  defp variants(name, %Discriminator{mapping: mapping}, _one_of, _context) when mapping == %{},
    do: raise("#{name}: its discriminator needs a mapping for the client to be generated")

  defp variants(name, discriminator, one_of, context) do
    %Discriminator{property_name: property, mapping: mapping} = discriminator

    components =
      Map.new(mapping, fn {value, target} ->
        {value, component!(name, target, context.components)}
      end)

    ensure_same_members!(name, one_of, Map.values(components))

    for {value, component} <- Enum.sort(components) do
      schema = variant_schema!(name, component, context.schemas_by_component)
      ensure_requires_and_fixes_discriminator!(name, schema, property, value)
      # As in the renderer, module names come from the committed API spec, at
      # generation time, never from a server's answer.
      # credo:disable-for-next-line Credo.Check.Warning.UnsafeToAtom
      {value, Module.concat(context.base_module, schema.module_name)}
    end
  end

  # The name of the existing component schema a mapping value targets.
  defp component!(name, target, components) do
    component = component_name!(name, target)

    if Map.has_key?(components, component),
      do: component,
      else: raise("#{name}: its discriminator maps to #{component}, which does not exist")
  end

  # A mapping value is a reference, or, as OpenAPI 3.0 allows, a bare
  # schema name: "RosterChanged" means #/components/schemas/RosterChanged.
  defp component_name!(_name, "#/components/schemas/" <> component), do: component

  defp component_name!(name, target) do
    if String.contains?(target, "#/"),
      do: raise("#{name}: its discriminator maps to #{target}, not to a component schema"),
      else: target
  end

  # The mapping must name exactly the schemas of the oneOf: a member it left
  # out would be missing from __variants__/0, so the client would skip that
  # domain event as unknown.
  defp ensure_same_members!(name, one_of, mapped_components) do
    members = MapSet.new(one_of, &member_name/1)
    mapped = MapSet.new(mapped_components)

    if members != mapped do
      only_in_one_of = names_or_none(MapSet.difference(members, mapped))
      only_in_mapping = names_or_none(MapSet.difference(mapped, members))

      raise "#{name}: its oneOf and its discriminator mapping name different schemas " <>
              "(only in the oneOf: #{only_in_one_of}; only in the mapping: #{only_in_mapping})"
    end
  end

  # oapi_generator records where it read each schema: a member referencing a
  # component was read at that component, an inline one inside the union.
  defp member_name(%SchemaSpec{"$oag_last_ref_path": ["components", "schemas", component]}),
    do: component

  defp member_name(%SchemaSpec{"$oag_last_ref_path": path}), do: Enum.join(path, "/")

  defp names_or_none(names) do
    case Enum.sort(names) do
      [] -> "none"
      sorted -> Enum.join(sorted, ", ")
    end
  end

  defp variant_schema!(name, component, schemas_by_component) do
    case Map.fetch(schemas_by_component, component) do
      {:ok, schema} ->
        schema

      :error ->
        raise "#{name}: its discriminator maps to #{component}, which is not an object schema"
    end
  end

  defp ensure_requires_and_fixes_discriminator!(name, %Schema{fields: fields}, property, value) do
    case Enum.find(fields, &(&1.name == property)) do
      %Field{type: {:const, ^value}, required: true} ->
        :ok

      %Field{type: {:const, ^value}} ->
        raise "#{name}: the variant mapped from #{inspect(value)} does not require #{property}"

      _other ->
        raise "#{name}: the variant mapped from #{inspect(value)} does not fix #{property} to it"
    end
  end

  # `rendered` holds the location of every file oapi_generator rendered in
  # this run: a file left on disk by an earlier run is no clash.
  defp write_union(name, property, variants, output, rendered) do
    relative_module = Naming.normalize_identifier(name, :camel)
    # credo:disable-for-next-line Credo.Check.Warning.UnsafeToAtom
    module = Module.concat(output[:base_module], relative_module)
    file = Path.join(output[:location], Macro.underscore(relative_module) <> ".ex")

    if MapSet.member?(rendered, file), do: raise("#{name}: #{file} already exists")

    File.write!(file, [union_source(name, module, property, variants), "\n"])
  end

  # The module's source, formatted, in the shape of the modules
  # oapi_generator writes: a heredoc moduledoc, then the type and functions.
  defp union_source(name, module, property, variants) do
    module_name = inspect(module)
    property_literal = inspect(property)

    union_type =
      Enum.map_join(variants, " | ", fn {_value, variant} -> inspect(variant) <> ".t()" end)

    variants_map =
      Enum.map_join(variants, ", ", fn {value, variant} ->
        inspect(value) <> " => " <> inspect(variant)
      end)

    Code.format_string!(~s'''
    defmodule #{module_name} do
      @moduledoc """
      Provides the type of a #{name}: one of its variants, told apart by their `#{property}`
      """

      @type t :: #{union_type}

      @doc false
      @spec __discriminator__() :: String.t()
      def __discriminator__, do: #{property_literal}

      @doc false
      @spec __variants__() :: %{String.t() => module()}
      def __variants__, do: %{#{variants_map}}
    end
    ''')
  end

  # Looked up by name, since a profile is typed on the command line and a
  # misspelled one is no existing atom.
  defp config(profile) do
    configured = Application.get_all_env(:oapi_generator)

    case Enum.find(configured, fn {name, _config} -> Atom.to_string(name) == profile end) do
      {_name, config} -> config
      nil -> raise "Profile #{profile} not found under :oapi_generator in config/config.exs"
    end
  end
end
