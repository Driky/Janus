defmodule Server.EventPlanning.Domain.EventDuration do
  @moduledoc """
  How long an event lasts, in whole minutes: at least 1 minute, at most 30
  days (43,200 minutes), long enough for a trip.
  """

  @enforce_keys [:minutes]
  defstruct [:minutes]

  @type t :: %__MODULE__{minutes: pos_integer()}

  @spec new(pos_integer()) :: {:ok, t()}
  def new(minutes), do: {:ok, %__MODULE__{minutes: minutes}}
end
