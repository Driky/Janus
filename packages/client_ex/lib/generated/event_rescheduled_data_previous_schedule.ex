defmodule Janus.Client.EventRescheduledDataPreviousSchedule do
  @moduledoc """
  Provides struct and type for a EventRescheduledDataPreviousSchedule
  """

  @type t :: %__MODULE__{
          duration_minutes: integer,
          starts_at: DateTime.t(),
          time_zone: String.t()
        }

  defstruct [:duration_minutes, :starts_at, :time_zone]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [duration_minutes: :integer, starts_at: {:string, "date-time"}, time_zone: :string]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:duration_minutes, :starts_at, :time_zone]
  end
end
