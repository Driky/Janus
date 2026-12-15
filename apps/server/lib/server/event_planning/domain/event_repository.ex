defmodule Server.EventPlanning.Domain.EventRepository do
  @moduledoc """
  Where events are kept, with the requests that drafted them. The
  infrastructure layer implements it over Postgres; the use cases reach
  storage only through it.
  """

  alias Server.EventPlanning.Domain.Ballot
  alias Server.EventPlanning.Domain.ChannelId
  alias Server.EventPlanning.Domain.DateChosen
  alias Server.EventPlanning.Domain.DatePoll
  alias Server.EventPlanning.Domain.DatePollClosed
  alias Server.EventPlanning.Domain.DiscordServerId
  alias Server.EventPlanning.Domain.DraftRequest
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventArchived
  alias Server.EventPlanning.Domain.EventCancelled
  alias Server.EventPlanning.Domain.EventDrafted
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.EventPublished
  alias Server.EventPlanning.Domain.EventRescheduled
  alias Server.EventPlanning.Domain.EventScheduled
  alias Server.EventPlanning.Domain.EventTookPlace
  alias Server.EventPlanning.Domain.IdempotencyKey
  alias Server.EventPlanning.Domain.Participation
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.PlaceSet
  alias Server.EventPlanning.Domain.RosterChanged
  alias Server.EventPlanning.Domain.Schedule

  @doc "A new, unused EventId, so an event has its ID before it is stored."
  @callback next_id() :: EventId.t()

  @doc """
  Stores a new draft, the request that drafted it and the domain events
  drafting it recorded, all or nothing. Refused when the acting Person
  already used the request's idempotency key, which happens when two
  requests with one key race: nothing is stored then.
  """
  @callback add_draft(Event.t(), DraftRequest.t(), [EventDrafted.t()]) ::
              :ok | {:error, :idempotency_key_taken}

  @doc """
  Stores the publishing of an event, its new status and forum channel, and
  the domain events publishing it recorded, all or nothing, provided the
  stored event is still a draft, and answers the event as stored, with the
  number of the schedule a fixed date's publishing sets. Refused when it is
  not, which happens when two publishes of one draft race: nothing is
  stored then.
  """
  @callback publish(Event.t(), [EventPublished.t()]) ::
              {:ok, Event.t()} | {:error, :not_a_draft}

  @doc """
  Stores the cancelling of an event, its new status, the close of
  `closed_poll`, the open date poll the cancel closed, nil when it closed
  none, and the domain events both recorded, all or nothing, provided what
  the cancel was decided on still holds when it is stored: the event is
  before Took place and not cancelled, and `closed_poll` is still open,
  or, for nil, no poll of it is. Answers the event as stored: only its
  status is written, so a write that committed since the caller read it,
  such as a publish fixing its forum channel, shows. The close freezes the
  poll's tally as
  `c:Server.EventPlanning.Domain.DatePollRepository.close/2` does. Refused
  (`:changed_since_read`) when it does not, which happens when another
  cancel, the marking as took place, or a close or an opening of a poll
  committed since the caller read them: nothing is stored then, and the
  caller decides the cancel again from what is stored. With
  `only_while_draft: true`, the stored event must still be a draft too, so
  a cancel consented to for a draft is refused once a publish committed
  since the caller read it.
  """
  @callback cancel(
              Event.t(),
              closed_poll :: DatePoll.t() | nil,
              [DatePollClosed.t() | EventCancelled.t(), ...],
              only_while_draft: boolean()
            ) :: {:ok, Event.t()} | {:error, :changed_since_read}

  @doc """
  Stores the place of an event and the domain events setting it
  recorded, all or nothing, provided the stored event still takes a
  place: before Took place and not cancelled, and answers the event as
  stored: only its place is written, so a write that committed since the
  caller read it, such as a publish fixing its forum channel, shows.
  Refused when it does not take one,
  which happens when a cancel or the marking as took place committed
  since the caller read it: nothing is stored then.
  """
  @callback set_place(Event.t(), [PlaceSet.t()]) ::
              {:ok, Event.t()} | {:error, :place_not_settable}

  @doc """
  Stores the date set on an event, its new status and schedule, the close
  of `closed_poll`, the open date poll the set date closed, nil when it
  closed none, and the domain events both recorded, all or nothing,
  provided what the set date was decided on still holds when it is stored:
  the event takes a date, gauging interest or picking a date, and
  `closed_poll` is still open, or, for nil, no poll of it is. Answers the
  event as stored, its schedule numbered with the Event version of its
  `EventScheduled`; the close freezes the poll's tally as
  `c:Server.EventPlanning.Domain.DatePollRepository.close/2` does. Refused
  (`:changed_since_read`) when it does not, which happens when another set
  date, a cancel, a close or an opening of a poll, or any other write that
  moved the event on, committed since the caller read them: nothing is
  stored then, and the caller decides the set date again from what is
  stored.
  """
  @callback set_date(
              Event.t(),
              closed_poll :: DatePoll.t() | nil,
              [DatePollClosed.t() | EventScheduled.t(), ...]
            ) :: {:ok, Event.t()} | {:error, :changed_since_read}

  @doc """
  Stores the picked date of an event as `c:set_date/3` stores a set one,
  `closed_poll` included, with the date option `chosen_poll` keeps as
  chosen: the poll picked from, whether the pick closed it or it was closed
  already. Refused (`:changed_since_read`) for the same reasons, and when
  `chosen_poll` is no longer the event's current poll, one opened since
  having replaced it.
  """
  @callback pick_date(
              Event.t(),
              closed_poll :: DatePoll.t() | nil,
              chosen_poll :: DatePoll.t(),
              [DatePollClosed.t() | DateChosen.t() | EventScheduled.t(), ...]
            ) :: {:ok, Event.t()} | {:error, :changed_since_read}

  @doc """
  Stores the date auto-accepted for an event at the deadline of `poll`, its
  open poll, closed by the domain and keeping the date option chosen, as
  `c:pick_date/4` stores a picked one, provided the ballots the poll's tally
  counts from then on are exactly `counted`, the ones the choice was decided
  from, in any order. Refused (`:changed_since_read`), nothing being stored,
  when they are not, which happens when a vote or a change of the roster
  committed since the caller read them, when the stored poll is closed
  already, or when the stored event no longer takes a date: the caller
  decides again from what is stored.
  """
  @callback auto_accept(
              Event.t(),
              poll :: DatePoll.t(),
              counted :: [Ballot.t()],
              [DatePollClosed.t() | DateChosen.t() | EventScheduled.t(), ...]
            ) :: {:ok, Event.t()} | {:error, :changed_since_read}

  @doc """
  Stores the reschedule of an event, its new schedule, the participations
  `turned_back`, each as the reschedule left it
  (`Server.EventPlanning.Domain.Participation.back_to_interested/1`), in
  its place on the roster, and the domain events the reschedule recorded,
  all or nothing, provided the stored event is still scheduled with the
  schedule `from` the caller read, and its participants Going are still
  exactly `going`, the PersonIds the caller read and decided from, and
  answers the event as stored. Refused when it is not, which happens when
  a cancel, the marking as took place, another reschedule or a change of a
  participant's Going committed since the caller read them
  (`:changed_since_read`): nothing is stored then, and the caller decides
  again from what is stored.
  """
  @callback reschedule(
              Event.t(),
              from :: Schedule.t(),
              going :: [PersonId.t()],
              turned_back :: [Participation.t()],
              [EventRescheduled.t() | RosterChanged.t()]
            ) :: {:ok, Event.t()} | {:error, :changed_since_read}

  @typedoc """
  Where a read of the ended scheduled events, or of the events due for
  archiving, stopped: the instant it ordered by (the end, or the instant
  the event took place) and the ID of the last event it read, as the
  store computed and ordered them, not as rebuilt from the event read,
  which could differ from the stored one.
  Only the repository looks inside it; the caller hands it back to read
  on.
  """
  @type cursor :: term()

  @typedoc """
  An event a read of the ended scheduled events, or of the events due for
  archiving, read: the event, or,
  for one stored as the domain no longer takes it (a rule tightened since
  it was written, or a row written past the repository), its ID and what
  mapping it raised.
  """
  @type read :: {:ok, Event.t()} | {:error, String.t(), Exception.t()}

  @doc """
  The scheduled events whose end has passed at `now`, an instant in UTC,
  at most `limit`, oldest end first, then by ID: from the first, or past
  `cursor`, where the caller's last read stopped, in that order, so a
  caller that leaves one scheduled still reads on past it. Each is
  answered as read, an event the domain no longer takes included, so that
  one never stops the caller reading on. Answers the cursor of the last
  event read with them, nil when it read none.
  """
  @callback ended_scheduled(DateTime.t(), cursor() | nil, pos_integer()) ::
              {[read()], cursor() | nil}

  @doc """
  The events that took place whose archiving delay, `archiving_delay` in
  milliseconds, has passed at `now` since they were marked as took place,
  as `Server.EventPlanning.Domain.Event.archive/3` decides it (a delay
  ending at `now` has not passed), at most `limit`, the one marked first
  first, then by ID: from the first, or past `cursor`, where the caller's
  last read stopped, in that order, so a caller that leaves one as it is
  still reads on past it. Each is answered as read, an event the domain
  no longer takes included. Answers the cursor of the last event read
  with them, nil when it read none.
  """
  @callback due_for_archiving(DateTime.t(), non_neg_integer(), cursor() | nil, pos_integer()) ::
              {[read()], cursor() | nil}

  @doc """
  Stores the marking of an event as took place, its new status, and the
  domain events marking it recorded, all or nothing, provided the stored
  event is still scheduled, with the date the caller read. Refused when
  it is not, which happens when another run marked it first (two servers
  side by side), or a cancel or a change of its date committed since the
  caller read it: nothing is stored then.
  """
  @callback mark_took_place(Event.t(), [EventTookPlace.t()]) :: :ok | {:error, :not_scheduled}

  @doc """
  Stores the archiving of an event, its new status, Done, and the domain
  events archiving it recorded, all or nothing, provided the stored event
  still took place. Refused when it does not, which happens when two
  archivings of one event race (the archiving jobs of two servers side
  by side):
  nothing is stored then.
  """
  @callback archive(Event.t(), [EventArchived.t()]) :: :ok | {:error, :not_took_place}

  @doc """
  Stores `post_id` as the forum post of the published event with the ID,
  unless it has one already, which it keeps: the first post stored wins,
  even against a record racing with it. Nothing tells which happened; the
  caller reads the event back.
  """
  @callback record_forum_post(EventId.t(), ChannelId.t()) :: :ok

  @doc "The event with the ID, whoever may see it."
  @callback fetch(EventId.t()) :: {:ok, Event.t()} | {:error, :not_found}

  @doc """
  At most `limit` of the events of the Discord server that `reader`, a Person or nil for a
  reader acting for no Person, may see, whose title contains `name`, whatever its case, newest drafted
  first (by EventId, a UUIDv7, which orders them by when they were
  drafted).
  """
  @callback find_by_title(DiscordServerId.t(), PersonId.t() | nil, String.t(), pos_integer()) ::
              [Event.t()]

  @typedoc """
  Which page of a Discord server's events to read, newest drafted first:
  the first, or the events right after an EventId in that order (older
  ones), or right before it (newer ones).
  """
  @type page :: :first | {:older_than, EventId.t()} | {:newer_than, EventId.t()}

  @typedoc """
  A page of a Discord server's events, newest drafted first, and whether
  events the reader may see lie beyond it on either side.
  """
  @type event_page :: %{events: [Event.t()], has_older: boolean(), has_newer: boolean()}

  @doc """
  The page `page` of at most `limit` of the events of the Discord server
  that `reader`, a Person, may see, newest drafted first (by EventId, a
  UUIDv7). Whether events lie beyond it is read from the same snapshot
  as the page.
  """
  @callback list_page(DiscordServerId.t(), PersonId.t(), page(), pos_integer()) :: event_page()

  @doc "The request the acting Person made under the idempotency key, if any."
  @callback find_draft_request(PersonId.t(), IdempotencyKey.t()) ::
              {:ok, DraftRequest.t()} | {:error, :not_found}

  @doc """
  The time zone of the event drafted last in the Discord server that has
  a schedule (a call for interest with no date has none), or nil when
  none was, or
  none drafted there has a schedule.
  """
  @callback latest_time_zone(DiscordServerId.t()) :: String.t() | nil
end
