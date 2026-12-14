defmodule Janus.Client.VoteOnDatePollRequest do
  @moduledoc """
  Provides struct and type for a VoteOnDatePollRequest
  """

  @type t :: %__MODULE__{
          acting_person_id: String.t(),
          answers: [Janus.Client.DatePollBallotAnswer.t()]
        }

  defstruct [:acting_person_id, :answers]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [acting_person_id: {:string, "uuid"}, answers: [{Janus.Client.DatePollBallotAnswer, :t}]]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:acting_person_id, :answers]
  end
end
