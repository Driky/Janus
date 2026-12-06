defmodule Server.EventPlanning.Domain.EventDate do
  @moduledoc """
  The day an event takes place on: a calendar day, with no time, that is
  not in the past anywhere on earth. No inhabited time zone is more than a
  day behind UTC, so yesterday in UTC is still today somewhere, and a day
  before it is past everywhere.

  The rule needs today's date in UTC, which the caller passes, so the
  domain reads no clock.
  """

  @enforce_keys [:value]
  defstruct [:value]

  @type t :: %__MODULE__{value: Date.t()}

  @spec new(Date.t(), Date.t()) :: {:ok, t()}
  def new(date, _today_in_utc), do: {:ok, %__MODULE__{value: date}}
end
