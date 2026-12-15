defmodule Server.EventPlanning.Infrastructure.BallotRecord do
  @moduledoc """
  A ballot as stored in `event_planning.date_poll_ballots`, with the
  instant its Person first voted in the poll and, once the poll closed,
  whether its tally counts it, nil until then. Not the domain's Ballot:
  `Server.EventPlanning.Infrastructure.EctoDatePollRepository` maps
  between them, reading its answers from
  `Server.EventPlanning.Infrastructure.BallotAnswerRecord`.
  """

  use Ecto.Schema

  @schema_prefix "event_planning"
  @primary_key false
  @timestamps_opts [type: :utc_datetime_usec]

  schema "date_poll_ballots" do
    field :date_poll_id, :binary_id, primary_key: true
    field :person_id, :binary_id, primary_key: true
    field :first_cast_at, :utc_datetime_usec
    field :counted, :boolean

    timestamps()
  end
end
