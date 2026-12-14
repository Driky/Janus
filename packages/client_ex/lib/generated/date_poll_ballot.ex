defmodule Janus.Client.DatePollBallot do
  @moduledoc """
  Provides struct and type for a DatePollBallot
  """

  @type t :: %__MODULE__{
          answers: [Janus.Client.DatePollBallotAnswer.t()],
          counted: boolean,
          person_id: String.t()
        }

  defstruct [:answers, :counted, :person_id]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [
      answers: [{Janus.Client.DatePollBallotAnswer, :t}],
      counted: :boolean,
      person_id: {:string, "uuid"}
    ]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:answers, :counted, :person_id]
  end
end
