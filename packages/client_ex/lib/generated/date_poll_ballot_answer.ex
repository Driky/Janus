defmodule Janus.Client.DatePollBallotAnswer do
  @moduledoc """
  Provides struct and type for a DatePollBallotAnswer
  """

  @type t :: %__MODULE__{answer: String.t(), option_id: String.t()}

  defstruct [:answer, :option_id]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [answer: {:enum, ["yes", "if_needed", "no"]}, option_id: {:string, "uuid"}]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:answer, :option_id]
  end
end
