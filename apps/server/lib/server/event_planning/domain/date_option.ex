defmodule Server.EventPlanning.Domain.DateOption do
  @moduledoc """
  One date option of a date poll: a candidate start for the event, a day
  and a time, as a UTC instant. Its duration and time zone are the
  poll's, which every date option of a poll shares.
  """

  alias Server.EventPlanning.Domain.DateOptionId

  @enforce_keys [:id, :starts_at]
  defstruct [:id, :starts_at]

  @type t :: %__MODULE__{id: DateOptionId.t(), starts_at: DateTime.t()}
end
