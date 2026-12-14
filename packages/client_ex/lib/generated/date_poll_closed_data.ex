defmodule Janus.Client.DatePollClosedData do
  @moduledoc """
  Provides struct and type for a DatePollClosedData
  """

  @type t :: %__MODULE__{date_poll_id: String.t(), event_id: String.t(), reason: String.t()}

  defstruct [:date_poll_id, :event_id, :reason]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [
      date_poll_id: {:string, "uuid"},
      event_id: {:string, "uuid"},
      reason: {:enum, ["deadline", "organizer", "pick", "set_date", "cancel"]}
    ]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:date_poll_id, :event_id, :reason]
  end
end
