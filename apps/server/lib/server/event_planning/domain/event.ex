defmodule Server.EventPlanning.Domain.Event do
  @moduledoc """
  The Event aggregate: a gathering a group plans together, in the Discord
  server whose forum it is posted in. It has at least one organizer, the
  Person who drafted it first, and its status follows the lifecycle of
  `Server.EventPlanning.Domain.EventStatus`.

  An event starts as a draft (`draft/8`) in its mode, how it starts: a
  fixed date, with a start and a duration, or a call for interest, to see
  who would come, with a tentative date or none. One of its organizers
  opens a date poll on a call for interest once it is published
  (`open_date_poll/4`): it then picks a date, with no schedule until its
  date is picked (`pick_date/5`) or set. Publishing
  it (`publish/3`) makes it visible to every reader and fixes the forum
  channel it is posted in, its forum post reference
  (`Server.EventPlanning.Domain.ForumPostReference`).

  A call for interest's date is tentative (`tentative_date?/1`) until one
  of its organizers sets its date (`set_date/3`), once it is published and
  before its date is fixed (gauging interest or picking a date), or picks
  it from the options of its date poll (`pick_date/5`), or the poll's clear
  leader is chosen at its deadline, nobody acting (`auto_accept/4`): that
  fixes it for good and makes it scheduled, `date_set` true from then on.
  A scheduled event's date moves by a reschedule (`reschedule/4`), which
  turns its participants Going back to Interested, their confirmation
  being for the old date.

  Its `schedule_event_version` names the change that set the moment it is
  scheduled for, the one people confirm Going for: the Event version of
  that domain event, the `EventPublished` of a fixed date, the
  `EventScheduled` of a date set, or the `EventRescheduled` of a
  reschedule that moved it. The Event version counts the domain events
  the store recorded about the event, so the store numbers it when it
  stores that change, and this module never sets it; nil until then, and
  for an event scheduled before the store kept it. A click on a button
  drawn for another date carries another version, and is refused. Its
  `date_changed_since_publishing` says whether a change after publishing,
  a date set or a reschedule that moved the moment, set that moment:
  false while publishing set it, or while the event has no date fixed.
  The store writes it in the statement that numbers the schedule, and
  this module never sets it either. A button with no number is taken only
  while it is false (see `answers_current_date/2`).

  Once published, it takes declarations of interest (`takes_interest/1`),
  declines, Can't make it (`takes_decline/1`), and withdrawals
  (`takes_withdrawal/1`), until it took place or is cancelled, and once
  scheduled, its date fixed for good, confirmations of Going
  (`takes_going/1`) too. Once scheduled,
  it is marked as took place (`mark_took_place/2`) when its end has
  passed, by the scheduler; cancelling it is refused from then on. Once
  it took place, it is archived (`archive/3`), Done, by the scheduler, once
  its archiving delay has passed, and its post is closed and locked.

  Its place, where it takes place as its organizers write it
  (`Server.EventPlanning.Domain.Place`), is nil while none is set. A draft
  is drafted with one when it is drafted again from a draft that has one;
  its organizers set, change or clear it (`set_place/3`) until it took
  place or was cancelled. The commitment deadline, settings and invite links
  join it with the stories that use them; until the settings do, every
  event accepts new attendees and has no maximum headcount, so neither
  refuses Going.
  """

  alias Server.EventPlanning.Domain.ChannelId
  alias Server.EventPlanning.Domain.DateChosen
  alias Server.EventPlanning.Domain.DatePoll
  alias Server.EventPlanning.Domain.DatePollOpened
  alias Server.EventPlanning.Domain.Description
  alias Server.EventPlanning.Domain.DiscordServerId
  alias Server.EventPlanning.Domain.EventArchived
  alias Server.EventPlanning.Domain.EventCancelled
  alias Server.EventPlanning.Domain.EventDrafted
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.EventPublished
  alias Server.EventPlanning.Domain.EventRescheduled
  alias Server.EventPlanning.Domain.EventScheduled
  alias Server.EventPlanning.Domain.EventStatus
  alias Server.EventPlanning.Domain.EventTookPlace
  alias Server.EventPlanning.Domain.ForumPostReference
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.Place
  alias Server.EventPlanning.Domain.PlaceSet
  alias Server.EventPlanning.Domain.RosterChanged
  alias Server.EventPlanning.Domain.Schedule
  alias Server.EventPlanning.Domain.Title

  @enforce_keys [
    :id,
    :discord_server_id,
    :status,
    :title,
    :description,
    :mode,
    :schedule,
    :organizer_ids
  ]
  defstruct @enforce_keys ++
              [
                place: nil,
                forum_post: nil,
                date_set: false,
                schedule_event_version: nil,
                date_changed_since_publishing: false,
                took_place_at: nil
              ]

  @typedoc """
  How an event starts, chosen when it is drafted: a fixed date, or a call
  for interest, to see who would come before the date is fixed.
  """
  @type mode :: :fixed_date | :call_for_interest

  @type t :: %__MODULE__{
          id: EventId.t(),
          discord_server_id: DiscordServerId.t(),
          status: EventStatus.t(),
          title: Title.t(),
          description: Description.t(),
          mode: mode(),
          schedule: Schedule.t() | nil,
          place: Place.t() | nil,
          organizer_ids: [PersonId.t(), ...],
          forum_post: ForumPostReference.t() | nil,
          date_set: boolean(),
          schedule_event_version: pos_integer() | nil,
          date_changed_since_publishing: boolean(),
          took_place_at: DateTime.t() | nil
        }

  @doc """
  Drafts an event in `mode` with `schedule`: a fixed date has one; a call
  for interest has a tentative one or none (nil). It is drafted with
  `place`, nil for none: a draft drafted again from another carries that
  one's place. A draft, private to its organizers until it is published,
  whose one organizer is `drafter`, and the `EventDrafted` it records,
  the one domain event drafting records: nothing set the place, so no
  `PlaceSet` is recorded for it.
  """
  @spec draft(
          EventId.t(),
          DiscordServerId.t(),
          PersonId.t(),
          Title.t(),
          Description.t(),
          mode(),
          Schedule.t() | nil,
          Place.t() | nil
        ) ::
          {t(), EventDrafted.t()}
  def draft(
        %EventId{} = id,
        %DiscordServerId{} = discord_server_id,
        %PersonId{} = drafter,
        %Title{} = title,
        %Description{} = description,
        mode,
        schedule,
        place
      )
      when ((mode == :fixed_date and is_struct(schedule, Schedule)) or
              (mode == :call_for_interest and
                 (is_struct(schedule, Schedule) or is_nil(schedule)))) and
             (is_struct(place, Place) or is_nil(place)) do
    event = %__MODULE__{
      id: id,
      discord_server_id: discord_server_id,
      status: :draft,
      title: title,
      description: description,
      mode: mode,
      schedule: schedule,
      place: place,
      organizer_ids: [drafter]
    }

    {event, %EventDrafted{event_id: id, mode: mode}}
  end

  @doc """
  Publishes the draft `event` in the forum channel `forum_channel_id`,
  which its forum post reference keeps for good, at `now`, the current
  instant, and the `EventPublished` it records. Its mode decides its
  status: a fixed date becomes scheduled, a call for interest gauges
  interest, with its tentative date or none. What `publishable/2` refuses
  is refused, and nothing is recorded.
  """
  @spec publish(t(), ChannelId.t(), DateTime.t()) ::
          {:ok, t(), EventPublished.t()} | {:error, :not_a_draft | :start_passed}
  def publish(%__MODULE__{} = event, %ChannelId{} = forum_channel_id, %DateTime{} = now) do
    with :ok <- publishable(event, now) do
      published = %{
        event
        | status: published_status(event.mode),
          forum_post: ForumPostReference.in_forum(forum_channel_id)
      }

      {:ok, published, %EventPublished{event_id: event.id}}
    end
  end

  @doc """
  Whether `event` may be published at `now`, the current instant, as far
  as the event itself says: only a draft is (`:not_a_draft` otherwise:
  already published, or cancelled), and not once its start has passed
  (`:start_passed`), by the rule drafting follows
  (`Server.EventPlanning.Domain.Schedule.start_passed?/2`), a tentative
  start included, so the forum never shows a moment already gone. A draft
  with no schedule has no start to pass. Checked in that order, so an event
  published already is told so whenever it starts.
  """
  @spec publishable(t(), DateTime.t()) :: :ok | {:error, :not_a_draft | :start_passed}
  def publishable(%__MODULE__{status: :draft, schedule: schedule}, %DateTime{} = now) do
    if start_passed?(schedule, now), do: {:error, :start_passed}, else: :ok
  end

  def publishable(%__MODULE__{}, %DateTime{}), do: {:error, :not_a_draft}

  @doc """
  Whether `event` takes a declaration of interest, as far as the event
  itself says: one gauging interest, picking a date or scheduled does; a
  draft does not, since it is not published (`:not_published`), nor one
  that took place, is settling up, done or cancelled
  (`:no_longer_open`).
  """
  @spec takes_interest(t()) :: :ok | {:error, :not_published | :no_longer_open}
  def takes_interest(%__MODULE__{status: :draft}), do: {:error, :not_published}

  def takes_interest(%__MODULE__{status: status}) do
    if status in EventStatus.taking_interest(), do: :ok, else: {:error, :no_longer_open}
  end

  @doc """
  Whether `event` takes a confirmation of Going, as far as the event
  itself says: only a scheduled one does, its date fixed for good. Refused
  in this order: a draft, since it is not published (`:not_published`);
  one that took place, is settling up, done or cancelled
  (`:no_longer_open`); one gauging interest or picking a date, not
  scheduled yet (`:not_scheduled`).

  Whether the event accepts new attendees, and its maximum headcount,
  will refuse Going too, but no event holds those settings yet: every
  event accepts new attendees and has no maximum headcount, so neither
  refuses anything now. The story that adds them adds their check here.
  """
  @spec takes_going(t()) :: :ok | {:error, :not_published | :no_longer_open | :not_scheduled}
  def takes_going(%__MODULE__{status: :draft}), do: {:error, :not_published}

  def takes_going(%__MODULE__{status: status}) do
    cond do
      status in EventStatus.taking_going() -> :ok
      status in EventStatus.taking_interest() -> {:error, :not_scheduled}
      true -> {:error, :no_longer_open}
    end
  end

  @doc """
  Whether an answer from a button drawn for the date set by the domain
  event of Event version `seen`, the schedule's number when the button
  was drawn (see the moduledoc), answers the date `event` has: refused
  (`:date_changed`) once another change set its date since, since the
  member never saw that one. `nil`, a button drawn with no number (by a
  bot older than the number, or for an event not scheduled), is taken
  only while the date is the one publishing set: once a date set or a
  reschedule changed it (`date_changed_since_publishing`), the post was
  drawn again with numbered buttons, so one with none was drawn for an
  older date.
  """
  @spec answers_current_date(t(), pos_integer() | nil) :: :ok | {:error, :date_changed}
  def answers_current_date(%__MODULE__{date_changed_since_publishing: true}, nil = _seen),
    do: {:error, :date_changed}

  def answers_current_date(%__MODULE__{}, nil = _seen), do: :ok
  def answers_current_date(%__MODULE__{schedule_event_version: seen}, seen), do: :ok
  def answers_current_date(%__MODULE__{}, _seen), do: {:error, :date_changed}

  @doc """
  Whether `event` takes a decline, Can't make it, as far as the event
  itself says: one gauging interest, picking a date or scheduled does; a
  draft does not, since it is not published (`:not_published`), nor one
  that took place, is settling up, done or cancelled
  (`:no_longer_open`).
  """
  @spec takes_decline(t()) :: :ok | {:error, :not_published | :no_longer_open}
  def takes_decline(%__MODULE__{status: :draft}), do: {:error, :not_published}

  def takes_decline(%__MODULE__{status: status}) do
    if status in EventStatus.taking_decline(), do: :ok, else: {:error, :no_longer_open}
  end

  @doc """
  Whether `event` takes a withdrawal, as far as the event itself says: one
  gauging interest, picking a date or scheduled does; a draft does not,
  since it is not published (`:not_published`), nor one that took place,
  is settling up, done or cancelled (`:no_longer_open`).
  """
  @spec takes_withdrawal(t()) :: :ok | {:error, :not_published | :no_longer_open}
  def takes_withdrawal(%__MODULE__{status: :draft}), do: {:error, :not_published}

  def takes_withdrawal(%__MODULE__{status: status}) do
    if status in EventStatus.taking_withdrawal(), do: :ok, else: {:error, :no_longer_open}
  end

  @doc """
  Cancels `event` for `acting_person_id`, and the `EventCancelled` it
  records. Cancelled is reachable from any status before Took place: a
  draft, an event gauging interest, picking a date or scheduled. Refused,
  recording nothing, in this order: to a Person who is not one of its
  organizers (`:not_an_organizer`), whatever their role in its Discord
  server; then once the event took place, is settling up or done
  (`:already_took_place`). An event cancelled already is answered as it
  is, with nothing recorded, so a retried click is harmless.

  With `only_while_draft: true`, the cancel an organizer consented to
  while the event was a draft, private to its organizers, it is refused
  last, recording nothing, once the event was published since
  (`:no_longer_a_draft`): cancelling it would then be public, which they
  never agreed to. An event cancelled already is still answered as it is.
  """
  @spec cancel(t(), PersonId.t(), only_while_draft: boolean()) ::
          {:ok, t(), [EventCancelled.t()]}
          | {:error, :not_an_organizer | :already_took_place | :no_longer_a_draft}
  def cancel(%__MODULE__{} = event, %PersonId{} = acting_person_id, options \\ []) do
    only_while_draft? = Keyword.get(options, :only_while_draft, false)

    cond do
      not organizer?(event, acting_person_id) ->
        {:error, :not_an_organizer}

      event.status in [:took_place, :settling_up, :done] ->
        {:error, :already_took_place}

      event.status == :cancelled ->
        {:ok, event, []}

      only_while_draft? and event.status != :draft ->
        {:error, :no_longer_a_draft}

      true ->
        {:ok, %{event | status: :cancelled},
         [%EventCancelled{event_id: event.id, person_id: acting_person_id}]}
    end
  end

  @doc """
  Sets the place of `event` to `place`, nil to clear it, for
  `acting_person_id`, and the `PlaceSet` it records. The place can be set,
  changed or cleared before the event took place: a draft, an event
  gauging interest, picking a date or scheduled. Refused, recording
  nothing, in this order: to a Person who is not one of its organizers
  (`:not_an_organizer`), whatever their role in its Discord server; then
  once the event took place, is settling up or done
  (`:already_took_place`); then once it is cancelled
  (`:already_cancelled`). The place it already has, none included, is
  answered as it is, with nothing recorded, so a retried submission is
  harmless.
  """
  @spec set_place(t(), Place.t() | nil, PersonId.t()) ::
          {:ok, t(), [PlaceSet.t()]}
          | {:error, :not_an_organizer | :already_took_place | :already_cancelled}
  def set_place(%__MODULE__{} = event, place, %PersonId{} = acting_person_id) do
    cond do
      not organizer?(event, acting_person_id) ->
        {:error, :not_an_organizer}

      event.status in [:took_place, :settling_up, :done] ->
        {:error, :already_took_place}

      event.status == :cancelled ->
        {:error, :already_cancelled}

      event.place == place ->
        {:ok, event, []}

      true ->
        {:ok, %{event | place: place},
         [%PlaceSet{event_id: event.id, person_id: acting_person_id, place: place}]}
    end
  end

  @doc """
  Sets the date of `event` to `schedule` for `acting_person_id`, fixing it
  for good, and the `EventScheduled` it records: the event is scheduled
  with that schedule, whatever tentative date it had. Only a published
  event whose date is not fixed yet takes one: one gauging interest or
  picking a date. Refused, recording nothing, in this order: to a Person
  who is not one of its organizers (`:not_an_organizer`), whatever their
  role in its Discord server; then a draft (`:not_published`), which gets
  its date by being drafted with it; then a scheduled event
  (`:already_scheduled`), whose date moves by a reschedule; then once the
  event took place, is settling up or done (`:already_took_place`); then
  once it is cancelled (`:already_cancelled`). The schedule's start is
  checked by whoever builds it (`Server.EventPlanning.Domain.Schedule.from_local/4`
  refuses a start before the current instant).
  """
  @spec set_date(t(), Schedule.t(), PersonId.t()) ::
          {:ok, t(), [EventScheduled.t()]}
          | {:error,
             :not_an_organizer
             | :not_published
             | :already_scheduled
             | :already_took_place
             | :already_cancelled}
  def set_date(%__MODULE__{} = event, %Schedule{} = schedule, %PersonId{} = acting_person_id) do
    with :ok <- takes_date(event, acting_person_id) do
      {scheduled, event_scheduled} = scheduled(event, schedule, acting_person_id)
      {:ok, scheduled, [event_scheduled]}
    end
  end

  # `event` with its date fixed to `schedule`, by `person_id`, nil when
  # nobody acted.
  defp scheduled(event, schedule, person_id) do
    {%{event | status: :scheduled, schedule: schedule, date_set: true},
     %EventScheduled{event_id: event.id, person_id: person_id, schedule: schedule}}
  end

  # Whether `event` takes a date from `acting_person_id`, however they give
  # it: set directly or picked from its poll.
  defp takes_date(event, acting_person_id) do
    cond do
      not organizer?(event, acting_person_id) ->
        {:error, :not_an_organizer}

      event.status == :draft ->
        {:error, :not_published}

      event.status == :scheduled ->
        {:error, :already_scheduled}

      event.status in [:took_place, :settling_up, :done] ->
        {:error, :already_took_place}

      event.status == :cancelled ->
        {:error, :already_cancelled}

      true ->
        :ok
    end
  end

  @doc """
  Picks the date of `event` for `acting_person_id` at `now`, the current
  instant: the date option of `current_poll`, the event's current poll, nil
  while none was ever opened, with the ID `option_id`, as sent
  (`Server.EventPlanning.Domain.DatePoll.choose/3`). The event is scheduled
  with the date option's start and the poll's duration and time zone, as a
  set date schedules it (`set_date/3`), and the poll keeps the choice. It
  records `DateChosen`, then `EventScheduled`. Closing the poll, if it is
  open, is `Server.EventPlanning.Domain.DatePoll.close_with_event/2`'s, whose
  `DatePollClosed` the caller records first, in the same transaction.

  Refused, recording nothing, in this order: what `set_date/3` refuses, for
  the same reasons; then an event on which no poll was ever opened
  (`:no_poll`); then what `Server.EventPlanning.Domain.DatePoll.choose/3`
  refuses.
  """
  @spec pick_date(t(), DatePoll.t() | nil, String.t(), PersonId.t(), DateTime.t()) ::
          {:ok, t(), DatePoll.t(), [DateChosen.t() | EventScheduled.t(), ...]}
          | {:error,
             :not_an_organizer
             | :not_published
             | :already_scheduled
             | :already_took_place
             | :already_cancelled
             | :no_poll
             | DatePoll.choose_error()}
  def pick_date(
        %__MODULE__{} = event,
        current_poll,
        option_id,
        %PersonId{} = acting_person_id,
        %DateTime{} = now
      ) do
    with :ok <- takes_date(event, acting_person_id),
         {:ok, poll} <- polled(current_poll),
         {:ok, poll, schedule} <- DatePoll.choose(poll, option_id, now) do
      chosen(event, poll, schedule, acting_person_id)
    end
  end

  @doc """
  Schedules `event` at `now`, the current instant, with the clear leader of
  `poll`, its poll that the deadline closes, when the poll's organizer chose
  auto-accept: the one date option ahead among the ballots of `roster`, the
  PersonIds of the participants on its roster
  (`Server.EventPlanning.Domain.DatePoll.choose_clear_leader/3`). As for a
  pick (`pick_date/5`), it records `DateChosen`, then `EventScheduled`, but
  with no Person: nobody acted. When there is no such date option, the date
  is the organizers' to pick: the event and the poll are answered as they
  are, with nothing recorded.

  Refused, recording nothing: an event that no longer picks a date
  (`:not_picking_a_date`).
  """
  @spec auto_accept(t(), DatePoll.t(), [PersonId.t()], DateTime.t()) ::
          {:ok, t(), DatePoll.t(), [DateChosen.t() | EventScheduled.t()]}
          | {:error, :not_picking_a_date}
  def auto_accept(
        %__MODULE__{status: :picking_a_date} = event,
        %DatePoll{} = poll,
        roster,
        %DateTime{} = now
      ) do
    case DatePoll.choose_clear_leader(poll, roster, now) do
      {:ok, poll, schedule} -> chosen(event, poll, schedule, nil)
      :none -> {:ok, event, poll, []}
    end
  end

  def auto_accept(%__MODULE__{}, %DatePoll{}, _roster, %DateTime{}),
    do: {:error, :not_picking_a_date}

  # `event` scheduled with the date option `poll` keeps as chosen, by
  # `person_id`, nil when nobody acted.
  defp chosen(event, poll, schedule, person_id) do
    {scheduled, event_scheduled} = scheduled(event, schedule, person_id)

    date_chosen = %DateChosen{
      event_id: event.id,
      date_poll_id: poll.id,
      option_id: poll.chosen_option_id,
      person_id: person_id
    }

    {:ok, scheduled, poll, [date_chosen, event_scheduled]}
  end

  defp polled(nil), do: {:error, :no_poll}
  defp polled(%DatePoll{} = poll), do: {:ok, poll}

  @doc """
  Opens the date poll `poll` on `event` for `acting_person_id`, given
  `current_poll`, the event's current poll, the one opened last, nil
  while none was ever opened, and the `DatePollOpened` it records: the
  event picks a date, and has no schedule any more, whatever tentative
  date it had, the poll's date options being its candidate starts. Only a
  published event whose date is not fixed yet takes a poll, and only one
  open at a time: one gauging interest, or picking a date with its
  current poll closed, which the new one replaces. Refused, recording
  nothing, in this order: to a Person who is not one of its organizers
  (`:not_an_organizer`), whatever their role in its Discord server; then
  a draft (`:not_published`); then a scheduled event
  (`:already_scheduled`); then once the event took place, is settling up
  or done (`:already_took_place`); then once it is cancelled
  (`:already_cancelled`); then while its current poll is still open
  (`:poll_already_open`). The poll's own rules are checked by whoever
  builds it (`Server.EventPlanning.Domain.DatePoll.open/2`).
  """
  @spec open_date_poll(t(), DatePoll.t(), PersonId.t(), DatePoll.t() | nil) ::
          {:ok, t(), [DatePollOpened.t()]}
          | {:error,
             :not_an_organizer
             | :not_published
             | :already_scheduled
             | :already_took_place
             | :already_cancelled
             | :poll_already_open}
  def open_date_poll(
        %__MODULE__{} = event,
        %DatePoll{} = poll,
        %PersonId{} = acting_person_id,
        current_poll
      ) do
    cond do
      not organizer?(event, acting_person_id) ->
        {:error, :not_an_organizer}

      event.status == :draft ->
        {:error, :not_published}

      event.status == :scheduled ->
        {:error, :already_scheduled}

      event.status in [:took_place, :settling_up, :done] ->
        {:error, :already_took_place}

      event.status == :cancelled ->
        {:error, :already_cancelled}

      poll_open?(current_poll) ->
        {:error, :poll_already_open}

      true ->
        {:ok, %{event | status: :picking_a_date, schedule: nil},
         [
           %DatePollOpened{
             event_id: event.id,
             date_poll_id: poll.id,
             person_id: acting_person_id
           }
         ]}
    end
  end

  defp poll_open?(nil), do: false
  defp poll_open?(%DatePoll{} = poll), do: DatePoll.open?(poll)

  @doc """
  Reschedules `event` to `schedule` for `acting_person_id`, moving its
  date, given `going`, the PersonIds of its participants Going, in the
  order they joined the roster, and the domain events it records:
  `EventRescheduled`, with the schedule set, the one it replaced and
  those whose Going it clears, then `RosterChanged` when it clears
  anyone. A confirmation was for the old moment, so a reschedule that
  moves the start instant or the duration clears `going`, each turned
  back to Interested (`Server.EventPlanning.Domain.Participation.back_to_interested/1`),
  and the domain event keeps who had confirmed; the repository stores
  that change with the event's. A change of time zone alone, at the same
  instant for as long (`Server.EventPlanning.Domain.Schedule.same_moment?/2`),
  keeps the moment people confirmed for: the zone is stored and
  `EventRescheduled` recorded, clearing nobody. Only a scheduled event has a date to move. Refused, recording
  nothing, in this order: to a Person who is not one of its organizers
  (`:not_an_organizer`), whatever their role in its Discord server; then
  a draft (`:not_published`), which gets its date by being drafted with
  it; then an event gauging interest or picking a date
  (`:not_scheduled`), whose date is set by `set_date/3`; then once the
  event took place, is settling up or done (`:already_took_place`); then
  once it is cancelled (`:already_cancelled`). The date it already has
  (the same start, zone and duration) is answered as it is, nothing
  recorded and nobody cleared, so a retried submission is harmless. The
  schedule's start is checked by the caller, against the current instant
  (`Server.EventPlanning.Domain.Schedule.not_past/2`), for a reschedule
  that moves the moment alone: the date it has, or the same moment in
  another zone, is taken while it is scheduled, its start passed or not.
  """
  @spec reschedule(t(), Schedule.t(), PersonId.t(), [PersonId.t()]) ::
          {:ok, t(), [EventRescheduled.t() | RosterChanged.t()]}
          | {:error,
             :not_an_organizer
             | :not_published
             | :not_scheduled
             | :already_took_place
             | :already_cancelled}
  def reschedule(
        %__MODULE__{} = event,
        %Schedule{} = schedule,
        %PersonId{} = acting_person_id,
        going
      ) do
    cond do
      not organizer?(event, acting_person_id) ->
        {:error, :not_an_organizer}

      event.status == :draft ->
        {:error, :not_published}

      event.status in [:gauging_interest, :picking_a_date] ->
        {:error, :not_scheduled}

      event.status in [:took_place, :settling_up, :done] ->
        {:error, :already_took_place}

      event.status == :cancelled ->
        {:error, :already_cancelled}

      same_schedule?(event.schedule, schedule) ->
        {:ok, event, []}

      true ->
        cleared = going_cleared(event.schedule, schedule, going)

        rescheduled = %EventRescheduled{
          event_id: event.id,
          person_id: acting_person_id,
          schedule: schedule,
          previous_schedule: event.schedule,
          going_cleared_person_ids: cleared
        }

        {:ok, %{event | schedule: schedule}, [rescheduled | roster_changed(event.id, cleared)]}
    end
  end

  # A confirmation was for the moment the event took place at: a change of
  # zone alone keeps it, and clears nobody.
  defp going_cleared(previous, schedule, going) do
    if Schedule.same_moment?(previous, schedule), do: [], else: going
  end

  # The same start, compared as instants, in the same zone, for as long.
  defp same_schedule?(%Schedule{} = current, %Schedule{} = other),
    do:
      DateTime.compare(current.starts_at, other.starts_at) == :eq and
        current.time_zone == other.time_zone and current.duration == other.duration

  # Nobody Going leaves the roster as it was.
  defp roster_changed(_event_id, []), do: []
  defp roster_changed(event_id, _going), do: [%RosterChanged{event_id: event_id}]

  @doc """
  Whether the date of `event` is tentative: a call for interest's date,
  the organizers' guess so far, until one of them sets the date
  (`set_date/3`), which fixes it for good. A fixed date is fixed from the
  start, and an event with no date has none to mark. The cards mark a
  tentative date as such.
  """
  @spec tentative_date?(t()) :: boolean()
  def tentative_date?(%__MODULE__{mode: :call_for_interest, schedule: %Schedule{}} = event),
    do: not event.date_set

  def tentative_date?(%__MODULE__{}), do: false

  @doc """
  Marks `event` as took place at `now`, the current instant, and the
  `EventTookPlace` it records: it is over, so the follow-ups it unlocks,
  such as remaining expenses, can start. It keeps `now` as the instant it
  took place, `took_place_at`, which its archiving delay runs from (see
  `archive/3`): an event marked late, its end having passed while the
  server was down, still gets the whole delay. The scheduler marks it; no
  Person acts. Refused, recording nothing, in this order: unless it is
  scheduled (`:not_scheduled`), since only a scheduled event has a date
  fixed for good (a draft, an event gauging interest, a tentative date
  included, or picking a date, a cancelled one, and one that took place
  already, is settling up or done, are never marked); then until its end,
  its start plus its duration, has passed (`:not_ended`), by
  `Server.EventPlanning.Domain.Schedule.end_passed?/2`: an event under
  way has not taken place yet.
  """
  @spec mark_took_place(t(), DateTime.t()) ::
          {:ok, t(), [EventTookPlace.t()]} | {:error, :not_scheduled | :not_ended}
  def mark_took_place(
        %__MODULE__{status: :scheduled, schedule: schedule} = event,
        %DateTime{} = now
      ) do
    if Schedule.end_passed?(schedule, now),
      do:
        {:ok, %{event | status: :took_place, took_place_at: now},
         [%EventTookPlace{event_id: event.id}]},
      else: {:error, :not_ended}
  end

  def mark_took_place(%__MODULE__{}, %DateTime{}), do: {:error, :not_scheduled}

  @doc """
  Archives `event`, which took place, at `now`, the current instant, once
  its archiving delay, `archiving_delay` in milliseconds, has passed since
  it was marked as took place (`took_place_at`), and the `EventArchived`
  it records: it is Done, over for good, and its post is closed and
  locked. The delay is what leaves room to record remaining expenses
  after the event; it runs from the marking, not from the event's end, so
  an event marked late still gets all of it. Until it has passed (one
  ending at `now` has not, as an end at it has not), the archiving is
  refused (`:not_due`), recording nothing. An event done already is
  answered as it is, with nothing recorded, whatever the instant, so
  archiving it again is harmless. Any other status is refused, recording
  nothing (`:not_took_place`): one before Took place is not over, one
  settling up still has transfers open, and a cancelled one is off.
  """
  @spec archive(t(), DateTime.t(), non_neg_integer()) ::
          {:ok, t(), [EventArchived.t()]} | {:error, :not_due | :not_took_place}
  def archive(
        %__MODULE__{status: :took_place, took_place_at: %DateTime{} = took_place_at} = event,
        %DateTime{} = now,
        archiving_delay
      )
      when is_integer(archiving_delay) and archiving_delay >= 0 do
    due_at = DateTime.add(took_place_at, archiving_delay, :millisecond)

    if DateTime.compare(due_at, now) == :lt,
      do: {:ok, %{event | status: :done}, [%EventArchived{event_id: event.id}]},
      else: {:error, :not_due}
  end

  def archive(%__MODULE__{status: :done} = event, %DateTime{}, archiving_delay)
      when is_integer(archiving_delay) and archiving_delay >= 0,
      do: {:ok, event, []}

  # An event that took place always has the instant it did, which the
  # marking sets and the table's check keeps: none is no refusal.
  def archive(%__MODULE__{status: status}, %DateTime{}, archiving_delay)
      when status != :took_place and is_integer(archiving_delay) and archiving_delay >= 0,
      do: {:error, :not_took_place}

  @doc """
  Records `post_id`, the forum post the bot created for the published
  `event`, in its forum post reference. The first post recorded wins (see
  `Server.EventPlanning.Domain.ForumPostReference.record_post/2`). A draft
  has no post (`:not_published`).
  """
  @spec record_forum_post(t(), ChannelId.t()) ::
          {:ok, t()} | {:error, :another_post_recorded | :not_published}
  def record_forum_post(
        %__MODULE__{forum_post: %ForumPostReference{} = forum_post} = event,
        post_id
      ) do
    with {:ok, forum_post} <- ForumPostReference.record_post(forum_post, post_id),
         do: {:ok, %{event | forum_post: forum_post}}
  end

  # A draft has no forum channel yet, so no post.
  def record_forum_post(%__MODULE__{forum_post: nil}, %ChannelId{}), do: {:error, :not_published}

  # The rule drafting follows too. A draft with no schedule (a call for
  # interest) has no start to pass.
  defp start_passed?(nil, _now), do: false
  defp start_passed?(%Schedule{} = schedule, now), do: Schedule.start_passed?(schedule, now)

  # A fixed date is scheduled; a call for interest gauges interest, as the
  # lifecycle has it, whether it has a tentative date or none.
  defp published_status(:fixed_date), do: :scheduled
  defp published_status(:call_for_interest), do: :gauging_interest

  @doc """
  Whether `person_id` is one of the organizers of `event`: the Person who
  drafted it, or one named co-organizer. No role makes anyone else one, a
  Discord server admin of its Discord server included.
  """
  @spec organizer?(t(), PersonId.t()) :: boolean()
  def organizer?(%__MODULE__{organizer_ids: organizer_ids}, %PersonId{} = person_id),
    do: person_id in organizer_ids

  @doc """
  Whether `reader`, a Person or nil for a reader acting for no Person, may
  see `event`. A draft is private to its organizers until it is
  published; once published, every reader sees it. A draft cancelled
  before it was published was never public, and stays private to its
  organizers: an event was published exactly when it has a forum post
  reference.
  """
  @spec visible_to?(t(), PersonId.t() | nil) :: boolean()
  # A reader acting for no Person organizes nothing.
  def visible_to?(%__MODULE__{forum_post: nil}, nil = _reader), do: false
  def visible_to?(%__MODULE__{forum_post: nil} = event, reader), do: organizer?(event, reader)
  def visible_to?(%__MODULE__{}, _reader), do: true
end
