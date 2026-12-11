defmodule Janus.Client.AttendanceConfirmed do
  @moduledoc """
  Provides struct and type for a AttendanceConfirmed
  """

  @type t :: %__MODULE__{
          data: Janus.Client.AttendanceConfirmedData.t(),
          id: String.t(),
          occurred_at: DateTime.t(),
          type: String.t()
        }

  defstruct [:data, :id, :occurred_at, :type]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [
      data: {Janus.Client.AttendanceConfirmedData, :t},
      id: {:string, "uuid"},
      occurred_at: {:string, "date-time"},
      type: {:const, "AttendanceConfirmed"}
    ]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:data, :id, :occurred_at, :type]
  end
end
