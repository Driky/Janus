defmodule ServerWeb.Schemas.WallClock do
  @moduledoc """
  How a request states a moment on the wall clock of an IANA time zone, to
  the minute and with no offset: `YYYY-MM-DDTHH:MM`. Every schema that
  takes one (a schedule's start, a date option's, a poll deadline) uses
  this pattern.
  """

  @pattern "^\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}$"

  @doc "The pattern of a moment on the wall clock, as a schema's `pattern` takes it."
  @spec pattern() :: String.t()
  def pattern, do: @pattern
end
