defmodule Janus.Client.Generator.Renderer do
  @moduledoc """
  The oapi_generator renderer `mix generate` uses (`renderer` in
  `config/config.exs`): the default renderer, plus a `__required__/1`
  function beside each schema's `__fields__/1`, and a nullable field typed
  as the union of its type and null in `__fields__/1`, which the default
  renderer leaves out.

  `__fields__/1` lists every field and its type but not whether the schema
  requires it, so `Janus.Client.Decoder` could not tell a missing required
  field from an absent optional one. `__required__/1` returns, for each type
  `__fields__/1` knows, the names of the fields the schema lists under
  `required`, sorted:

      def __required__(:t) do
        [:message]
      end

  It never writes the module that holds the synthetic operations
  `Janus.Client.Generator` adds to reach every component schema
  (`Janus.Client.Generator.synthetic_module/0`), so they appear nowhere in
  the generated code. It fails instead when the spec files anything else
  under that module, a schema or a real operation, which would otherwise
  vanish from the client.

  It lives outside `lib/` because it uses oapi_generator, a dev and test
  dependency: it compiles in dev and test only (`elixirc_paths/1` in
  `mix.exs`), so it stays out of the bot.
  """

  use OpenAPI.Renderer

  alias Janus.Client.Generator
  alias OpenAPI.Processor.Operation
  alias OpenAPI.Processor.Schema
  alias OpenAPI.Processor.Schema.Field
  alias OpenAPI.Renderer.File
  alias OpenAPI.Renderer.Util

  @impl OpenAPI.Renderer
  def write(state, %File{module: module} = file) do
    if module == Generator.synthetic_module(),
      do: ensure_only_synthetic!(file),
      else: OpenAPI.Renderer.write(state, file)
  end

  # The synthetic operations' module is never written, so anything else the
  # spec files under it would vanish from the client without a word.
  defp ensure_only_synthetic!(%File{module: module, operations: operations, schemas: schemas}) do
    stray_schemas = Enum.map(schemas, &"the schema #{inspect(module)}.#{&1.type_name}()")

    stray_operations =
      for %Operation{request_method: method, request_path: path} <- operations,
          not Generator.synthetic_path?(path),
          do: "the operation #{method |> Atom.to_string() |> String.upcase()} #{path}"

    case stray_schemas ++ stray_operations do
      [] ->
        :ok

      strays ->
        raise "#{inspect(module)} is reserved for the synthetic operations of " <>
                "Janus.Client.Generator, yet the spec puts #{Enum.join(strays, ", ")} into it"
    end
  end

  @impl OpenAPI.Renderer
  def render_schema_field_function(state, schemas) do
    fields_function =
      OpenAPI.Renderer.Schema.render_field_function(state, Enum.map(schemas, &with_null_types/1))

    Util.clean_list([fields_function, render_required_function(schemas)])
  end

  # The default renderer writes a nullable field's type in __fields__/1
  # without null, though its typespec allows nil, so the decoder would
  # refuse the null the spec allows. A nullable field's type is written as
  # the union of its type and null instead, as the typespec reads it.
  defp with_null_types(%Schema{fields: fields} = schema) do
    fields =
      Enum.map(fields, fn
        %Field{nullable: true, type: type} = field -> %{field | type: {:union, [type, :null]}}
        field -> field
      end)

    %{schema | fields: fields}
  end

  defp render_required_function([]), do: []

  defp render_required_function(schemas) do
    docstring = quote(do: @doc(false))
    typespec = quote(do: @spec(__required__(atom) :: [atom]))

    header =
      if Enum.any?(schemas, &(&1.type_name == :t)) do
        quote(do: def(__required__(type \\ :t)))
      end

    function_clauses =
      schemas
      |> Enum.sort_by(& &1.type_name)
      |> Enum.map(&render_required_function_clause/1)

    Util.clean_list([docstring, typespec, header, function_clauses])
  end

  defp render_required_function_clause(%Schema{fields: fields, type_name: type}) do
    required_names =
      fields
      |> Enum.filter(fn %Field{private: private?, required: required?} ->
        required? and not private?
      end)
      # The names come from the committed API spec, at generation time, as in
      # the default renderer's __fields__/1: never from a server's answer.
      # credo:disable-for-next-line Credo.Check.Warning.UnsafeToAtom
      |> Enum.map(&String.to_atom(&1.name))
      |> Enum.sort()

    quote do
      def __required__(unquote(type)) do
        unquote(required_names)
      end
    end
  end
end
