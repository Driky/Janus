defmodule Server.EventPlanning.Infrastructure.BallotAnswerRecord do
  @moduledoc """
  One answer of a ballot as stored in `event_planning.date_poll_answers`:
  the poll, the Person, the date option and the answer.
  `Server.EventPlanning.Infrastructure.EctoDatePollRepository` maps it to
  the domain's Ballot.
  """

  use Ecto.Schema

  @schema_prefix "event_planning"
  @primary_key false

  schema "date_poll_answers" do
    field :date_poll_id, :binary_id, primary_key: true
    field :person_id, :binary_id, primary_key: true
    field :option_id, :binary_id, primary_key: true
    field :answer, Ecto.Enum, values: [:yes, :if_needed, :no]
  end
end
