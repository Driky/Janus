defmodule Server.EventPlanning.Domain.EventDate do
  @moduledoc """
  The day an event takes place on: a calendar day, with no time, that is
  not in the past anywhere on earth. No inhabited time zone is more than a
  day behind UTC, so yesterday in UTC is still today somewhere, and a day
  before it is past everywhere.

  The rule needs today's date in UTC, which the caller passes, so the
  domain reads no clock.
  """

  alias Server.EventPlanning.Domain.DomainError

  @enforce_keys [:value]
  defstruct [:value]

  @type t :: %__MODULE__{value: Date.t()}

  @doc """
  The day `date`, refused when it is before yesterday in UTC, given
  `today_in_utc`, today's date in UTC.
  """
  @spec new(Date.t(), Date.t()) :: {:ok, t()} | {:error, DomainError.reason()}
  def new(%Date{} = date, %Date{} = today_in_utc) do
    if Date.before?(date, Date.add(today_in_utc, -1)),
      do: {:error, {:invalid, "the date is in the past"}},
      else: {:ok, %__MODULE__{value: date}}
  end
end
