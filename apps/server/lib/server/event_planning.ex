defmodule Server.EventPlanning do
  @moduledoc """
  The Event Planning bounded context, core: the events a group plans
  together, from a private draft to an archived post.

  This module is the context's public API, the one the web layer calls. Its
  layers are the sub-boundaries `Server.EventPlanning.Domain`,
  `Server.EventPlanning.Application` and
  `Server.EventPlanning.Infrastructure` (see `Server.Layer`). Its tables
  live in the Postgres schema `event_planning`.
  """

  # Interface code may use domain types, never the layers' modules that act
  # on them. The web layer reads the Event this API returns, with its
  # forum post reference, asks its Schedule for the instant it ends, reads
  # the DatePoll an opening returns, the DatePollView a read of an
  # event's poll, a vote or an early close returns, with its Ballots, reads
  # the Participation a declaration of interest or a confirmation of
  # attendance returns, checks the cursor of a page of the event list with
  # Domain.EventId's new/1, and
  # implements the ForumChannels port drafting and publishing read a
  # Discord server's forum channel through.
  use Boundary,
    deps: [Server.Repo, Server.DomainEvents],
    exports: [
      Application.DatePollView,
      Domain.Ballot,
      Domain.ChannelId,
      Domain.DatePoll,
      Domain.Event,
      Domain.EventId,
      Domain.ForumChannels,
      Domain.ForumPostReference,
      Domain.Participation,
      Domain.Schedule
    ]

  alias Server.EventPlanning.Application.CancelEvent
  alias Server.EventPlanning.Application.CloseDatePoll
  alias Server.EventPlanning.Application.ConfirmAttendance
  alias Server.EventPlanning.Application.CountParticipations
  alias Server.EventPlanning.Application.DatePollView
  alias Server.EventPlanning.Application.DeclareInterest
  alias Server.EventPlanning.Application.DeclineParticipation
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.FindEventsByName
  alias Server.EventPlanning.Application.GetDatePoll
  alias Server.EventPlanning.Application.GetDraftToDraftAgain
  alias Server.EventPlanning.Application.GetEvent
  alias Server.EventPlanning.Application.GetPersonalEventView
  alias Server.EventPlanning.Application.GetRoster
  alias Server.EventPlanning.Application.LatestTimeZone
  alias Server.EventPlanning.Application.ListEvents
  alias Server.EventPlanning.Application.OpenDatePoll
  alias Server.EventPlanning.Application.PickDate
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.Application.RecordForumPost
  alias Server.EventPlanning.Application.RescheduleEvent
  alias Server.EventPlanning.Application.SetDate
  alias Server.EventPlanning.Application.SetPlace
  alias Server.EventPlanning.Application.VoteOnDatePoll
  alias Server.EventPlanning.Application.WithdrawParticipation
  alias Server.EventPlanning.Domain.DatePoll
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.Participation
  alias Server.EventPlanning.Infrastructure.EctoDatePollRepository
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.EctoParticipationRepository

  @doc """
  Drafts an event, private to its organizers until it is published, and
  records `EventDrafted`, at `now` (the current instant by default), which
  its start may not be before, and says whether it drafted the event or
  answered a retry with the event its first request drafted. It reads the
  Discord server's forum channel through `forum_channels`, an
  implementation of `Server.EventPlanning.Domain.ForumChannels`; see
  `Server.EventPlanning.Application.DraftEvent`.
  """
  @spec draft_event(DraftEvent.input(), module(), DateTime.t()) ::
          {:ok, Event.t(), DraftEvent.outcome()}
          | {:error, DraftEvent.error() | :no_forum_channel}
  def draft_event(input, forum_channels, now \\ DateTime.utc_now()),
    do: DraftEvent.run(EctoEventRepository, forum_channels, input, now)

  @doc """
  The event as the acting Person, or a reader acting for no Person (nil),
  may see it; see `Server.EventPlanning.Application.GetEvent`.
  """
  @spec get_event(GetEvent.input()) :: {:ok, Event.t()} | {:error, :not_found}
  def get_event(input), do: GetEvent.run(EctoEventRepository, input)

  @doc """
  The personal event view of the acting Person: the event as they may
  see it, their participation in it, nil while they have none, and its
  roster, in the order its participants joined it; see
  `Server.EventPlanning.Application.GetPersonalEventView`.
  """
  @spec get_personal_event_view(GetPersonalEventView.input()) ::
          {:ok, GetPersonalEventView.view()} | {:error, :not_found}
  def get_personal_event_view(input),
    do: GetPersonalEventView.run(EctoEventRepository, EctoParticipationRepository, input)

  @doc """
  At most 25 events of a Discord server whose title contains a name, as
  the acting Person, or a reader with no Person yet (nil), may see them,
  newest drafted first, each with the Person's participation in it; see
  `Server.EventPlanning.Application.FindEventsByName`.
  """
  @spec find_events_by_name(FindEventsByName.input()) :: {:ok, [FindEventsByName.entry()]}
  def find_events_by_name(input),
    do: FindEventsByName.run(EctoEventRepository, EctoParticipationRepository, input)

  @doc """
  A page of at most 25 events of a Discord server, as the acting Person
  may see them, newest drafted first, each with the Person's participation
  in it, and whether events lie beyond the page on either side; see
  `Server.EventPlanning.Application.ListEvents`.
  """
  @spec list_events(ListEvents.input()) :: {:ok, ListEvents.page()}
  def list_events(input),
    do: ListEvents.run(EctoEventRepository, EctoParticipationRepository, input)

  @doc """
  The draft the acting Person drafts again from, as one of its organizers;
  see `Server.EventPlanning.Application.GetDraftToDraftAgain`.
  """
  @spec get_draft_to_draft_again(GetDraftToDraftAgain.input()) ::
          {:ok, Event.t()} | {:error, :not_found | :not_a_draft}
  def get_draft_to_draft_again(input),
    do: GetDraftToDraftAgain.run(EctoEventRepository, input)

  @doc """
  Publishes a draft in the forum channel its Discord server has now, read
  through `forum_channels`, an implementation of
  `Server.EventPlanning.Domain.ForumChannels`, at `now` (the current
  instant by default), which a draft's start may not be before, and records
  `EventPublished`; see `Server.EventPlanning.Application.PublishEvent`.
  """
  @spec publish_event(PublishEvent.input(), module(), DateTime.t()) ::
          {:ok, Event.t()}
          | {:error, :not_found | :not_a_draft | :start_passed | :no_forum_channel}
  def publish_event(input, forum_channels, now \\ DateTime.utc_now()),
    do: PublishEvent.run(EctoEventRepository, forum_channels, input, now)

  @doc """
  Declares the acting Person's interest in an event, which puts them on
  its roster, Interested, a Going or Declined participant included, and
  records `InterestDeclared`, then
  `RosterChanged`, or answers a Person already Interested with their
  participation, recording nothing;
  see `Server.EventPlanning.Application.DeclareInterest`.
  """
  @spec declare_interest(DeclareInterest.input()) ::
          {:ok, Participation.t()} | {:error, :not_found | :not_published | :no_longer_open}
  def declare_interest(input),
    do: DeclareInterest.run(EctoEventRepository, EctoParticipationRepository, input)

  @doc """
  Confirms the acting Person's attendance at a scheduled event, which
  makes them, a participant on its roster, Going, and records
  `AttendanceConfirmed`, then `RosterChanged`, or answers a participant
  already Going with their participation, recording nothing; see
  `Server.EventPlanning.Application.ConfirmAttendance`.
  """
  @spec confirm_attendance(ConfirmAttendance.input()) ::
          {:ok, Participation.t()} | {:error, ConfirmAttendance.error()}
  def confirm_attendance(input),
    do: ConfirmAttendance.run(EctoEventRepository, EctoParticipationRepository, input)

  @doc """
  Declines the acting Person's participation in a published event, Can't
  make it, recording `ParticipationDeclined`, then `RosterChanged` when
  they were on its roster, or answers a Person already Declined as they
  are, recording nothing; see
  `Server.EventPlanning.Application.DeclineParticipation`.
  """
  @spec decline_participation(DeclineParticipation.input()) ::
          {:ok, Participation.t()} | {:error, DeclineParticipation.error()}
  def decline_participation(input),
    do: DeclineParticipation.run(EctoEventRepository, EctoParticipationRepository, input)

  @doc """
  Withdraws a participant on an event's roster, Interested or Going, who
  becomes Withdrawn, off it, recording `ParticipantWithdrew`, then
  `RosterChanged`, or answers one Withdrawn already as they are,
  recording nothing; see
  `Server.EventPlanning.Application.WithdrawParticipation`.
  """
  @spec withdraw_participation(WithdrawParticipation.input()) ::
          {:ok, Participation.t()} | {:error, WithdrawParticipation.error()}
  def withdraw_participation(input),
    do: WithdrawParticipation.run(EctoEventRepository, EctoParticipationRepository, input)

  @doc """
  Cancels an event before it took place, for one of its organizers, and
  records `EventCancelled`, its date poll closed first if it is open,
  recording `DatePollClosed`, or answers an event cancelled already as it
  is, recording nothing; see `Server.EventPlanning.Application.CancelEvent`.
  """
  @spec cancel_event(CancelEvent.input()) :: {:ok, Event.t()} | {:error, CancelEvent.error()}
  def cancel_event(input), do: CancelEvent.run(EctoEventRepository, EctoDatePollRepository, input)

  @doc """
  Sets the place of an event before it took place, for one of its
  organizers, or clears it, and records `PlaceSet`, or answers the place
  it already has with the event as it is, recording nothing; see
  `Server.EventPlanning.Application.SetPlace`.
  """
  @spec set_place(SetPlace.input()) :: {:ok, Event.t()} | {:error, SetPlace.error()}
  def set_place(input), do: SetPlace.run(EctoEventRepository, input)

  @doc """
  The roster of a published event, for a reader acting for no Person; see
  `Server.EventPlanning.Application.GetRoster`.
  """
  @spec get_roster(String.t()) :: {:ok, [Participation.t()]} | {:error, :not_found}
  def get_roster(event_id),
    do: GetRoster.run(EctoEventRepository, EctoParticipationRepository, event_id)

  @doc """
  Sets the date of an event gauging interest or picking a date, for one
  of its organizers, fixing it for good: its date poll closes if it is
  open, recording `DatePollClosed`, then it becomes scheduled and records
  `EventScheduled`; see `Server.EventPlanning.Application.SetDate`.
  """
  @spec set_date(SetDate.input()) :: {:ok, Event.t()} | {:error, SetDate.error()}
  def set_date(input),
    do: SetDate.run(EctoEventRepository, EctoDatePollRepository, input, DateTime.utc_now())

  @doc """
  Opens a date poll on an event gauging interest, or picking a date with
  its poll closed, which the new one replaces, for one of its organizers:
  the event picks a date, its tentative date cleared, and
  `DatePollOpened` is recorded; see
  `Server.EventPlanning.Application.OpenDatePoll`.
  """
  @spec open_date_poll(OpenDatePoll.input()) ::
          {:ok, DatePoll.t()} | {:error, OpenDatePoll.error()}
  def open_date_poll(input),
    do: OpenDatePoll.run(EctoEventRepository, EctoDatePollRepository, input, DateTime.utc_now())

  @doc """
  The current date poll of an event, as the acting Person, or a reader
  acting for no Person (nil), may see the event; see
  `Server.EventPlanning.Application.GetDatePoll`.
  """
  @spec get_date_poll(GetDatePoll.input()) ::
          {:ok, DatePollView.t()} | {:error, :event_not_found | :no_poll}
  def get_date_poll(input),
    do:
      GetDatePoll.run(
        EctoEventRepository,
        EctoDatePollRepository,
        EctoParticipationRepository,
        input
      )

  @doc """
  Casts the acting Person's ballot in an event's open date poll, for a
  participant on its roster, replacing the one they cast before:
  `AvailabilitySubmitted` the first time, `AvailabilityChanged` for
  different answers, nothing for the same ones; see
  `Server.EventPlanning.Application.VoteOnDatePoll`.
  """
  @spec vote_on_date_poll(VoteOnDatePoll.input()) ::
          {:ok, DatePollView.t()} | {:error, VoteOnDatePoll.error()}
  def vote_on_date_poll(input),
    do:
      VoteOnDatePoll.run(
        EctoEventRepository,
        EctoDatePollRepository,
        EctoParticipationRepository,
        input
      )

  @doc """
  Reschedules a scheduled event, for one of its organizers, moving its
  date and turning every participant Going back to Interested, recording
  `EventRescheduled`, then `RosterChanged` when anyone was Going, or
  answers the date it already has with the event as it is, recording
  nothing; see `Server.EventPlanning.Application.RescheduleEvent`.
  """
  @spec reschedule_event(RescheduleEvent.input()) ::
          {:ok, Event.t()} | {:error, RescheduleEvent.error()}
  def reschedule_event(input),
    do:
      RescheduleEvent.run(
        EctoEventRepository,
        EctoParticipationRepository,
        input,
        DateTime.utc_now()
      )

  @doc """
  Closes an event's open date poll before its deadline, for one of its
  organizers, choosing no date, and records `DatePollClosed`, or answers a
  poll closed already as it is, recording nothing; see
  `Server.EventPlanning.Application.CloseDatePoll`.
  """
  @spec close_date_poll(CloseDatePoll.input()) ::
          {:ok, DatePollView.t()} | {:error, CloseDatePoll.error()}
  def close_date_poll(input),
    do:
      CloseDatePoll.run(
        EctoEventRepository,
        EctoDatePollRepository,
        EctoParticipationRepository,
        input
      )

  @doc """
  Picks the date of an event from its current date poll, for one of its
  organizers, fixing it for good: the poll closes if it is open, recording
  `DatePollClosed`, then the event becomes scheduled with the date option,
  recording `DateChosen` and `EventScheduled`; see
  `Server.EventPlanning.Application.PickDate`.
  """
  @spec pick_date(PickDate.input()) :: {:ok, Event.t()} | {:error, PickDate.error()}
  def pick_date(input),
    do: PickDate.run(EctoEventRepository, EctoDatePollRepository, input, DateTime.utc_now())

  @doc """
  How many participants the event `event_id`, read already, has in each
  status; see `Server.EventPlanning.Application.CountParticipations`.
  """
  @spec participation_counts(String.t()) :: CountParticipations.counts()
  def participation_counts(event_id),
    do: CountParticipations.run(EctoParticipationRepository, event_id)

  @doc """
  Records the forum post the bot created for a published event, the first
  one recorded winning; see
  `Server.EventPlanning.Application.RecordForumPost`.
  """
  @spec record_forum_post(RecordForumPost.input()) ::
          {:ok, Event.t()} | {:error, RecordForumPost.error()}
  def record_forum_post(input), do: RecordForumPost.run(EctoEventRepository, input)

  @doc """
  The time zone of the event drafted last in the Discord server
  `discord_server_id` that has one (a call for interest with no date has
  none), or nil
  when none was.
  """
  @spec latest_time_zone(String.t()) :: {:ok, String.t() | nil}
  def latest_time_zone(discord_server_id),
    do: LatestTimeZone.run(EctoEventRepository, discord_server_id)
end
