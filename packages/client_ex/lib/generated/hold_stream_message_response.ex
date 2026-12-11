defmodule Janus.Client.HoldStreamMessageResponse do
  @moduledoc """
  Provides struct and type for a HoldStreamMessageResponse
  """

  @type t :: %__MODULE__{
          consumer: String.t(),
          event_id: String.t(),
          outcome: String.t(),
          position: String.t()
        }

  defstruct [:consumer, :event_id, :outcome, :position]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [
      consumer: :string,
      event_id: {:string, "uuid"},
      outcome: {:enum, ["held", "not_frozen"]},
      position: :string
    ]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:consumer, :event_id, :outcome, :position]
  end
end
