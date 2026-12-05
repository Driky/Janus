defmodule Janus.Client.DomainEvent do
  @moduledoc """
  Provides the type of a DomainEvent: one of its variants, told apart by their `type`
  """

  @type t :: Janus.Client.EventCancelled.t() | Janus.Client.RosterChanged.t()

  @doc false
  @spec __discriminator__() :: String.t()
  def __discriminator__, do: "type"

  @doc false
  @spec __variants__() :: %{String.t() => module()}
  def __variants__,
    do: %{
      "EventCancelled" => Janus.Client.EventCancelled,
      "RosterChanged" => Janus.Client.RosterChanged
    }
end
