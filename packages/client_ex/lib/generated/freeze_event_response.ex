defmodule Janus.Client.FreezeEventResponse do
  @moduledoc """
  Provides struct and type for a FreezeEventResponse
  """

  @type t :: %__MODULE__{
          consumer: String.t(),
          event_id: String.t(),
          frozen_at: DateTime.t(),
          position: String.t()
        }

  defstruct [:consumer, :event_id, :frozen_at, :position]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [
      consumer: :string,
      event_id: {:string, "uuid"},
      frozen_at: {:string, "date-time"},
      position: :string
    ]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:consumer, :event_id, :frozen_at, :position]
  end
end
