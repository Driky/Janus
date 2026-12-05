defmodule Janus.Client.Generator.Processor do
  @moduledoc """
  The oapi_generator processor `mix generate` uses (`processor` in
  `config/config.exs`): the default processor, except that it files every
  synthetic operation `Janus.Client.Generator` adds under
  `Janus.Client.Generator.synthetic_module/0`, a module the renderer never
  writes (see `Janus.Client.Generator.Renderer`).

  It lives outside `lib/` because it uses oapi_generator, a dev and test
  dependency, like the renderer.
  """

  use OpenAPI.Processor

  alias Janus.Client.Generator
  alias OpenAPI.Spec.Path.Operation, as: OperationSpec

  @impl OpenAPI.Processor
  def operation_module_names(state, %OperationSpec{"$oag_path": path} = operation_spec) do
    if Generator.synthetic_path?(path),
      do: [Generator.synthetic_module()],
      else: OpenAPI.Processor.operation_module_names(state, operation_spec)
  end
end
