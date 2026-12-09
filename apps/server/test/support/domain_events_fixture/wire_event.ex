defmodule Server.DomainEventsFixture.WireEvent do
  @moduledoc """
  A fixture domain event recorded under any type, with any payload: it
  stands in for a context's domain event in the tests of the domain event
  stream, which only sees an outbox row's type and payload.
  """

  @enforce_keys [:type, :payload]
  defstruct @enforce_keys

  @type t :: %__MODULE__{type: String.t(), payload: map()}

  @spec new(String.t(), map()) :: t()
  def new(type, payload), do: %__MODULE__{type: type, payload: payload}

  @doc "A RosterChanged domain event, as the API spec describes it, about a new gathering."
  @spec roster_changed() :: t()
  def roster_changed, do: new("RosterChanged", %{"event_id" => Ecto.UUID.generate()})
end
