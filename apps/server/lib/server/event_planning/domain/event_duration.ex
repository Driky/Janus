defmodule Server.EventPlanning.Domain.EventDuration do
  @moduledoc """
  How long an event lasts, in whole minutes: at least 1 minute, at most 30
  days (43,200 minutes), long enough for a trip.
  """

  alias Server.EventPlanning.Domain.DomainError

  @enforce_keys [:minutes]
  defstruct [:minutes]

  @type t :: %__MODULE__{minutes: pos_integer()}

  @max_minutes 43_200

  @spec new(term()) :: {:ok, t()} | {:error, DomainError.reason()}
  def new(minutes) when is_integer(minutes) and minutes in 1..@max_minutes,
    do: {:ok, %__MODULE__{minutes: minutes}}

  def new(_minutes),
    do: {:error, {:invalid, "a duration is a whole number of minutes, from 1 to #{@max_minutes}"}}

  @doc "Like `new/1`, for trusted input: raises `DomainError` when the value breaks the rule."
  @spec new!(pos_integer()) :: t()
  def new!(minutes) do
    case new(minutes) do
      {:ok, valid} -> valid
      {:error, reason} -> raise DomainError, reason
    end
  end
end
