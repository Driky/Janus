defmodule Server.EventPlanning.Domain.Ballot do
  @moduledoc """
  One Person's ballot in a date poll, their availability: one answer for
  every date option of the poll, in the order of the poll's options. A
  poll holds one per Person who voted, replaced whole by each vote. The
  tally counts it while its Person is on the event's roster
  (`Server.EventPlanning.Domain.DatePoll.counted?/2`).

  An answer is yes, if needed or no. A Person who answered yes or if
  needed to a date option is available for it. Discord gives yes or no;
  the web grid gives if needed too.
  """

  alias Server.EventPlanning.Domain.DateOptionId
  alias Server.EventPlanning.Domain.PersonId

  @enforce_keys [:person_id, :answers]
  defstruct @enforce_keys

  @typedoc "One answer to one date option."
  @type answer :: :yes | :if_needed | :no

  @type t :: %__MODULE__{
          person_id: PersonId.t(),
          answers: [{DateOptionId.t(), answer()}, ...]
        }

  @answers [:yes, :if_needed, :no]

  @doc "The answers a ballot gives a date option: yes, if needed and no."
  @spec answers() :: [answer(), ...]
  def answers, do: @answers

  @doc "The answer `ballot` gives the date option `option_id`."
  @spec answer(t(), DateOptionId.t()) :: answer()
  def answer(%__MODULE__{answers: answers}, %DateOptionId{} = option_id) do
    {^option_id, answer} = List.keyfind(answers, option_id, 0)
    answer
  end
end
