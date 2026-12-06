defmodule Janus.Client.ReportParkedStreamMessageReplayRequest do
  @moduledoc """
  Provides struct and type for a ReportParkedStreamMessageReplayRequest
  """

  @type t :: %__MODULE__{error: String.t() | nil, outcome: String.t(), replay: integer}

  defstruct [:error, :outcome, :replay]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [error: :string, outcome: {:enum, ["handled", "failed"]}, replay: :integer]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:outcome, :replay]
  end
end
