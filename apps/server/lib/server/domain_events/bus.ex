defmodule Server.DomainEvents.Bus do
  @moduledoc """
  Dispatches published events to the in-process handlers registered for
  their domain event's module.
  """

  alias Server.DomainEvents.Published

  @type handler :: (Published.t() -> :ok | {:error, term()})
  @type t :: %__MODULE__{handlers: %{module() => [{atom(), handler()}]}}

  defstruct handlers: %{}

  @spec new() :: t()
  def new, do: %__MODULE__{}

  @doc "Registers `handler`, named `name`, for the events of `event_module`."
  @spec on(t(), module(), atom(), handler()) :: t()
  def on(%__MODULE__{} = bus, event_module, name, handler)
      when is_atom(event_module) and is_atom(name) and is_function(handler, 1) do
    entry = {name, handler}
    %{bus | handlers: Map.update(bus.handlers, event_module, [entry], &(&1 ++ [entry]))}
  end

  @spec dispatch(t(), [Published.t()]) :: :ok
  def dispatch(%__MODULE__{} = bus, published) do
    for %Published{event: %event_module{}} = event <- published,
        {_name, handler} <- Map.get(bus.handlers, event_module, []) do
      handler.(event)
    end

    :ok
  end
end
