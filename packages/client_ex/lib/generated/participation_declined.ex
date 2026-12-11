defmodule Janus.Client.ParticipationDeclined do
  @moduledoc """
  Provides struct and type for a ParticipationDeclined
  """

  @type t :: %__MODULE__{
          data: Janus.Client.ParticipationDeclinedData.t(),
          event_id: String.t(),
          event_version: integer,
          id: String.t(),
          occurred_at: DateTime.t(),
          type: String.t()
        }

  defstruct [:data, :event_id, :event_version, :id, :occurred_at, :type]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [
      data: {Janus.Client.ParticipationDeclinedData, :t},
      event_id: {:string, "uuid"},
      event_version: :integer,
      id: {:string, "uuid"},
      occurred_at: {:string, "date-time"},
      type: {:const, "ParticipationDeclined"}
    ]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:data, :event_id, :event_version, :id, :occurred_at, :type]
  end
end
