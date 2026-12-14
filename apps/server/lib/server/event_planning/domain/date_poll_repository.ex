defmodule Server.EventPlanning.Domain.DatePollRepository do
  @moduledoc """
  Where date polls are kept, with their date options. The infrastructure
  layer implements it over Postgres; the use cases reach storage only
  through it.
  """

  alias Server.EventPlanning.Domain.AvailabilityChanged
  alias Server.EventPlanning.Domain.AvailabilitySubmitted
  alias Server.EventPlanning.Domain.Ballot
  alias Server.EventPlanning.Domain.DateOptionId
  alias Server.EventPlanning.Domain.DatePoll
  alias Server.EventPlanning.Domain.DatePollId
  alias Server.EventPlanning.Domain.DatePollOpened
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventId

  @doc "A new, unused DatePollId, so a poll has its ID before it is stored."
  @callback next_id() :: DatePollId.t()

  @doc "A new, unused DateOptionId, so a date option has its ID before it is stored."
  @callback next_option_id() :: DateOptionId.t()

  @doc """
  Stores the opening of a poll: the poll with its date options, the new
  status of its event, which picks a date with no schedule, and the
  domain events opening it recorded, all or nothing, provided the stored
  event still takes a poll: gauging interest, or picking a date with no
  poll open, and answers the poll as stored. Refused when it does not,
  which happens when another opening, a set date, a cancel or any other
  write that moved its status on committed since the caller read it:
  nothing is stored then.
  """
  @callback open(Event.t(), DatePoll.t(), [DatePollOpened.t()]) ::
              {:ok, DatePoll.t()} | {:error, :not_openable}

  @doc """
  The current poll of the event with the ID: the one opened last, open or
  closed, whatever the event's status since, with its ballots in the
  order their Persons first voted, those who voted at the same instant by
  PersonId.
  """
  @callback current(EventId.t()) :: {:ok, DatePoll.t()} | {:error, :not_found}

  @doc """
  Stores `ballot` in `poll`, replacing whole the one its Person cast
  before, and the domain events the vote recorded, all or nothing,
  provided what the vote was decided on still holds when it is stored:
  the event picks a date, `poll` is open, the Person is on the event's
  roster, and the ballot stored is `previous`, nil for none. Refused
  (`:stale`) when it does not, which happens when a close, a set date, a
  cancel, a change of the Person's participation or another vote of
  theirs committed since the caller read them: nothing is stored then,
  and the caller decides the vote again from what is stored.
  """
  @callback cast(
              DatePoll.t(),
              Ballot.t(),
              previous :: Ballot.t() | nil,
              [AvailabilitySubmitted.t() | AvailabilityChanged.t(), ...]
            ) :: :ok | {:error, :stale}
end
