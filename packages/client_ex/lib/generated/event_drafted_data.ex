defmodule Janus.Client.EventDraftedData do
  @moduledoc """
  Provides struct and type for a EventDraftedData
  """

  @type t :: %__MODULE__{event_id: String.t(), mode: String.t()}

  defstruct [:event_id, :mode]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [event_id: {:string, "uuid"}, mode: {:enum, ["fixed_date", "call_for_interest"]}]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:event_id, :mode]
  end
end
