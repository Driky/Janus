defmodule Bot.Discord.Application.Server do
  @moduledoc """
  The port through which the use cases reach the server. The infrastructure
  layer implements it over HTTP, through the generated client.
  """

  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.DiscordMember
  alias Bot.Discord.Domain.DraftEventForm
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventListEntry
  alias Bot.Discord.Domain.EventListPage
  alias Bot.Discord.Domain.ForumSetup
  alias Bot.Discord.Domain.PersonalEventView
  alias Bot.Discord.Domain.RosterParticipant

  @typedoc """
  A role a member holds in the Discord server they act in, as the server's
  role check decides it: `:discord_server_admin`, the Discord server admin
  role, when they hold admin rights there.
  """
  @type role :: :discord_server_admin

  @typedoc """
  The Person behind a Discord member: their ID on the server, whether this
  call registered them, and the roles they hold in the Discord server they
  act in, none outside any Discord server. Only the roles this bot knows
  are listed: one the server added later is left out. A handler that gates
  on a role checks for it in `roles`, such as
  `:discord_server_admin in person.roles`.
  """
  @type resolved_person :: %{person_id: String.t(), created?: boolean(), roles: [role()]}

  @doc """
  Pings the server. Returns the message it answered, or an error whose
  reason the implementation has already logged.
  """
  @callback ping() :: {:ok, message :: String.t()} | {:error, reason :: term()}

  @doc """
  Resolves the Person behind a Discord member, whom the server registers on
  first sight, sending the Discord server they act in and whether they
  hold admin rights there. Returns the Person with their roles, or an error
  whose reason the implementation has already logged.
  """
  @callback resolve_person(DiscordMember.t()) ::
              {:ok, resolved_person()} | {:error, reason :: term()}

  @doc """
  Saves `forum_id`, a decimal string, as the forum channel of the Discord
  server `member` acts in, replacing the one it had, sending the member
  who picked it, as `c:resolve_person/1` does, since the server saves it
  only for a Discord server admin there. Returns `:ok`, or an error whose
  coarse reason (`t:Bot.Discord.Domain.ForumSetup.server_failure/0`) says
  what may fix it, the implementation having already logged the whole
  cause. Unlike the other calls, its reason is coarse, since the setup's
  reply tells the member who ran `/setup` what to do from it.
  """
  @callback set_forum_channel(DiscordMember.t(), forum_id :: String.t()) ::
              :ok | {:error, ForumSetup.server_failure()}

  @typedoc """
  A draft to record: the acting Person, the member (the Discord server they
  act in and their admin rights there), the idempotency key that makes a
  retried request draft once, what the form asks for, and the draft a
  Draft again form drafts again from, by its event ID, nil for a new
  event: the server gives the new draft that draft's place, which the
  form cannot carry.
  """
  @type draft_request :: %{
          person_id: String.t(),
          member: DiscordMember.t(),
          idempotency_key: String.t(),
          draft: DraftEventForm.draft(),
          drafted_again_from: String.t() | nil
        }

  @typedoc """
  Why the server did not draft, coarse, as the reply tells the member what
  to do (see `t:Bot.Discord.Domain.DraftEventReply.failure/0`).
  """
  @type draft_failure ::
          :unavailable
          | :no_forum_channel
          | :blank_title
          | :unknown_time_zone
          | {:refused_start, String.t()}
          | :rejected

  @doc """
  Drafts an event, private to its organizers. Returns the event as the
  server drafted it, or a coarse reason, the implementation having logged
  the whole cause. The implementation tries once more, with the same key,
  when the first attempt may not have reached the server or failed there.
  """
  @callback draft_event(draft_request()) :: {:ok, Event.t()} | {:error, draft_failure()}

  @typedoc """
  Why the server did not give an event: none has the ID, or the Person may
  not see it (a draft of someone else's, which the server does not tell
  apart from a missing event); the server could not be reached, timed out,
  failed, gave up waiting for the request or limited the bot's rate; or it
  refused the request otherwise.
  """
  @type read_failure :: :not_found | :unavailable | :rejected

  @doc """
  Reads the event `event_id` as the Person `person_id` may see it, or as a
  reader acting for no Person (nil), as the domain event handlers do, who
  sees published events only. An event picking a date comes with its
  current date poll (`Bot.Discord.Domain.Event`'s `date_poll`), which its
  cards show in the date's place. Returns the event, or a coarse reason,
  the implementation having logged the whole cause.
  """
  @callback get_event(event_id :: String.t(), person_id :: String.t() | nil) ::
              {:ok, Event.t()} | {:error, read_failure()}

  @doc """
  Reads the event `event_id` as `c:get_event/2` does for a reader acting
  for no Person, waiting briefly, as an acknowledgement does that must
  reach Discord within its 3 seconds, such as the Set date button's form,
  prefilled with the event's tentative date. It reads no date poll, so
  an event picking a date comes without its own. It has no side effect.
  """
  @callback get_event_briefly(event_id :: String.t()) ::
              {:ok, Event.t()} | {:error, read_failure()}

  @doc """
  Reads the current date poll of the event `event_id`, the one opened
  last, open or closed, as the Person `person_id` may see the event, with
  its tally and their own answers. Returns the poll, `:no_poll` for an
  event on which none was ever opened, or a coarse reason, as for
  `c:get_event/2`, the implementation having logged the whole cause.
  """
  @callback get_date_poll(event_id :: String.t(), person_id :: String.t()) ::
              {:ok, DatePoll.t()} | {:error, :no_poll | read_failure()}

  @doc """
  Reads the current date poll of the event `event_id` as
  `c:get_date_poll/2` does, for a reader acting for no Person, waiting
  briefly, as `c:get_event_briefly/1` does: the Open date poll form opens
  with the duration and time zone of the poll closed before. It has no
  side effect.
  """
  @callback get_date_poll_briefly(event_id :: String.t()) ::
              {:ok, DatePoll.t()} | {:error, :no_poll | read_failure()}

  @doc """
  Reads the personal event view of the Person `person_id` for the event
  `event_id`: the event as they may see it, their participation status
  and the event's roster. Returns the view, or a coarse reason, as for
  `c:get_event/2`, the implementation having logged the whole cause.
  """
  @callback get_personal_event_view(event_id :: String.t(), person_id :: String.t()) ::
              {:ok, PersonalEventView.t()} | {:error, read_failure()}

  @doc """
  Reads the roster of the event `event_id` as a reader acting for no
  Person, as the domain event handlers do, who sees published events
  only: the participants Interested or Going, in the order they joined
  it, each with their Discord user ID, nil for a web-only Person.
  Returns it, or a coarse reason, as for `c:get_event/2`, the
  implementation having logged the whole cause.
  """
  @callback get_event_roster(event_id :: String.t()) ::
              {:ok, [RosterParticipant.t()]} | {:error, read_failure()}

  @typedoc """
  A one-time effect of a domain event about an Event, such as the confirm
  request of an `EventScheduled`: the effect's name (`"confirm_request"`)
  and the domain event, named by its Event and the Event version it
  produced.
  """
  @type one_time_effect :: %{
          effect: String.t(),
          event_id: String.t(),
          event_version: pos_integer()
        }

  @typedoc """
  What the server answers a claim of a one-time effect: `:first` when no
  run claimed it before, so none did any of it; `:resumed` when a run
  claimed it, never completed it and its lease is over, or the run is
  `claimant` itself, so part of it may be done, with when a run first
  claimed it, at the server's database time, the earliest any of it can
  have been done; `:held` while another run holds it; `:completed` once a
  run did it whole.
  """
  @type claim :: :first | {:resumed, first_claimed_at :: DateTime.t()} | :held | :completed

  @doc """
  Claims the one-time `effect` for the run `claimant`, for `lease_ms`
  milliseconds from now, under the bot's consumer, before the run does it.
  Returns the server's answer, or a coarse reason (`:unavailable` for a
  failure that may pass), the implementation having logged the whole
  cause.
  """
  @callback claim_one_time_effect(
              effect :: one_time_effect(),
              claimant :: String.t(),
              lease_ms :: pos_integer()
            ) :: {:ok, claim()} | {:error, :unavailable | :rejected}

  @doc """
  Records the one-time `effect` the run claimed as done whole, under the
  bot's consumer, so that every later claim of it answers `:completed`.
  Returns `:ok`, or a coarse reason, as for `c:claim_one_time_effect/3`,
  the implementation having logged the whole cause.
  """
  @callback complete_one_time_effect(effect :: one_time_effect()) ::
              :ok | {:error, :unavailable | :rejected}

  @doc """
  Finds at most 25 events of the Discord server `server_id` whose title
  contains `name`, as the Discord user `user_id` may see them, newest
  drafted first, each with their own participation status in it. The
  server registers nobody for it, so it can come before the Person is
  resolved, on each keystroke of an autocomplete. The implementation waits
  briefly, since Discord takes the suggestions within its 3 seconds.
  Returns the entries, or a coarse reason, the implementation having
  logged the whole cause, never the name.
  """
  @callback find_events_by_name(
              user_id :: String.t(),
              server_id :: String.t(),
              name :: String.t()
            ) :: {:ok, [EventListEntry.t()]} | {:error, :unavailable | :rejected}

  @typedoc """
  Which page of a Discord server's events to read, newest drafted first:
  the first, or the events drafted right before the event with the ID
  (`{:older_than, event_id}`, the page an Older button carries the oldest
  event of) or right after it (`{:newer_than, event_id}`, a Newer
  button's newest).
  """
  @type event_list_page :: :first | {:older_than, String.t()} | {:newer_than, String.t()}

  @doc """
  Reads the page `page` of the events of the Discord server `server_id`
  as the Person `person_id` may see them: at most 25, newest drafted
  first, each with their own participation status in it, and whether
  events lie beyond the page on either side. Returns the page, or a
  coarse reason, the implementation having logged the whole cause.
  """
  @callback list_events(
              server_id :: String.t(),
              person_id :: String.t(),
              page :: event_list_page()
            ) :: {:ok, EventListPage.t()} | {:error, :unavailable | :rejected}

  @doc """
  Asks the server for the next retry of the Event `event_id` now, when it
  is frozen for the bot's domain event stream: a draw of its forum post
  from a setup card succeeded, so the stream messages the server holds
  back for it need not wait for the retry's schedule. The server does
  nothing when the Event is not frozen or a retry of it is in flight.
  Returns `:ok`, or an error whose reason the implementation has already
  logged.
  """
  @callback retry_frozen_event(event_id :: String.t()) :: :ok | {:error, reason :: term()}

  @doc """
  Reads the Discord user ID of the Discord account linked to the Person
  `person_id`, which a domain event names by PersonId alone, so the bot
  can mention them: nil for a Person with no Discord account (a web-only
  Person). Returns it, or a coarse reason, as for `c:get_event/2`, the
  implementation having logged the whole cause: `:not_found` only when
  the server says no Person has the PersonId (a merge of two Persons will
  leave one gone); a server that does not know the operation is
  `:rejected`. It needs no display name in the server's answer, so it
  reads a server older than `c:get_person_discord_account_and_name/1`.
  """
  @callback get_person_discord_account(person_id :: String.t()) ::
              {:ok, discord_user_id :: String.t() | nil} | {:error, read_failure()}

  @typedoc """
  How a Person is named in Discord: the Discord user ID of their Discord
  account, nil for a Person with none (a web-only Person), and the
  display name they go by, which names one who cannot be mentioned.
  """
  @type person_naming :: %{discord_user_id: String.t() | nil, display_name: String.t()}

  @doc """
  Reads the Discord account of the Person `person_id`, as
  `c:get_person_discord_account/1` does, with the display name they go
  by, so the bot can name a Person it cannot mention, such as a
  participant who withdrew, named to the organizers. Fails as
  `c:get_person_discord_account/1` does.
  """
  @callback get_person_discord_account_and_name(person_id :: String.t()) ::
              {:ok, person_naming()} | {:error, read_failure()}

  @typedoc """
  Who publishes: the acting Person. Only the event's organizers publish
  it, whatever their role in its Discord server, so the Discord server
  the member acts in does not go with it.
  """
  @type publish_request :: %{person_id: String.t()}

  @typedoc """
  Why the server did not publish: no event the Person may see
  (`:not_found`); the event is not a draft, already published or
  cancelled (`:not_a_draft`); its start has passed (`:start_passed`); its
  Discord server has no forum channel yet (`:no_forum_channel`); the
  server could not be reached, timed out, failed, gave up waiting for the
  request or limited the bot's rate (`:unavailable`); or it refused the
  request otherwise (`:rejected`).
  """
  @type publish_failure ::
          :not_found
          | :not_a_draft
          | :start_passed
          | :no_forum_channel
          | :unavailable
          | :rejected

  @doc """
  Publishes the draft `event_id`. Returns the event as the server
  published it, or a coarse reason, the implementation having logged the
  whole cause. It is not tried again: a publish that reached the server
  is refused as not a draft the second time.
  """
  @callback publish_event(event_id :: String.t(), publish_request()) ::
              {:ok, Event.t()} | {:error, publish_failure()}

  @typedoc """
  Who cancels: the acting Person. Only the event's organizers cancel it,
  whatever their role in its Discord server, so the Discord server the
  member acts in does not go with it. With `only_while_draft: true`, the
  cancel an organizer confirmed while the event was a draft, the server
  cancels it only while it still is one.
  """
  @type cancel_request :: %{
          required(:person_id) => String.t(),
          optional(:only_while_draft) => boolean()
        }

  @typedoc """
  Why the server did not cancel: no event the Person may see
  (`:not_found`); the Person does not organize the event
  (`:not_an_organizer`); the event took place, is settling up or done
  (`:already_took_place`); the cancel was given only while a draft and
  the event was published since (`:no_longer_a_draft`); the server could
  not be reached, timed out, failed, gave up waiting for the request or
  limited the bot's rate (`:unavailable`); or it refused the request
  otherwise (`:rejected`).
  """
  @type cancel_failure ::
          :not_found
          | :not_an_organizer
          | :already_took_place
          | :no_longer_a_draft
          | :unavailable
          | :rejected

  @doc """
  Cancels the event `event_id`, before it took place: it is off. An event
  cancelled already is answered as it is, the server recording nothing.
  Returns the event as the server cancelled it, or a coarse reason, the
  implementation having logged the whole cause.
  """
  @callback cancel_event(event_id :: String.t(), cancel_request()) ::
              {:ok, Event.t()} | {:error, cancel_failure()}

  @typedoc """
  Who sets the place, and the place: the acting Person, and the place as
  typed, or nil to clear it. Only the event's organizers set it, whatever
  their role in its Discord server, so the Discord server the member acts
  in does not go with it.
  """
  @type set_place_request :: %{person_id: String.t(), place: String.t() | nil}

  @typedoc """
  Why the server did not set the place: no event the Person may see
  (`:not_found`); the Person does not organize the event
  (`:not_an_organizer`); the event took place, is settling up or done
  (`:already_took_place`); it is cancelled (`:already_cancelled`); the
  place is over the 1024 characters the server keeps
  (`:place_too_long`); the server could not be reached, timed out,
  failed, gave up waiting for the request or limited the bot's rate
  (`:unavailable`); or it refused the request otherwise (`:rejected`).
  """
  @type set_place_failure ::
          :not_found
          | :not_an_organizer
          | :already_took_place
          | :already_cancelled
          | :place_too_long
          | :unavailable
          | :rejected

  @doc """
  Sets the place of the event `event_id`, or clears it. The place it
  already has is answered with the event as the server stores it, the
  server recording nothing. Returns the event as the server stored it, or
  a coarse reason, the implementation having logged the whole cause,
  naming the event and the Person, never the place the request carried;
  like any call's, it quotes the start of an error answer's body, or of
  an answer it cannot decode, which could hold the place.
  """
  @callback set_place(event_id :: String.t(), set_place_request()) ::
              {:ok, Event.t()} | {:error, set_place_failure()}

  @typedoc """
  Who opens the date poll, and the poll as the Open date poll form reads
  it (`t:Bot.Discord.Domain.DatePoll.stated/0`). Only the event's
  organizers open one, whatever their role in its Discord server, so the
  Discord server the member acts in does not go with it.
  """
  @type open_date_poll_request :: %{person_id: String.t(), poll: DatePoll.stated()}

  @typedoc """
  Why the server opened no date poll: no event the Person may see
  (`:not_found`); the Person does not organize the event
  (`:not_an_organizer`); the event is a draft (`:not_published`), its
  current poll is still open (`:poll_already_open`), its date is fixed
  already (`:already_scheduled`), it took place, is settling up or done
  (`:already_took_place`), or it is cancelled (`:already_cancelled`); the
  time zone is one the server does not know (`:unknown_time_zone`); the
  server refused the duration (`:refused_duration`), how many date
  options there are, with its words (`{:refused_options, why}`), one
  date option, by its place in the list from 0, with its words
  (`{:refused_option, index, why}`: in the past, repeating an earlier
  one, or skipped by the zone's clocks), or the deadline, with its words
  (`{:refused_deadline, why}`); the server could not be reached, timed
  out, failed, gave up waiting for the request or limited the bot's rate
  (`:unavailable`); or it refused the request otherwise (`:rejected`).
  """
  @type open_date_poll_failure ::
          :not_found
          | :not_an_organizer
          | :not_published
          | :poll_already_open
          | :already_scheduled
          | :already_took_place
          | :already_cancelled
          | :unknown_time_zone
          | :refused_duration
          | {:refused_options, String.t()}
          | {:refused_option, non_neg_integer(), String.t()}
          | {:refused_deadline, String.t()}
          | :unavailable
          | :rejected

  @doc """
  Opens a date poll on the event `event_id`: the event is picking a
  date, its tentative date cleared. Returns the poll as the server
  stored it, or a coarse reason, the implementation having logged the
  whole cause. It is not tried again: an opening that reached the server
  is refused as open already the second time.
  """
  @callback open_date_poll(event_id :: String.t(), open_date_poll_request()) ::
              {:ok, DatePoll.t()} | {:error, open_date_poll_failure()}

  @typedoc """
  Why the server closed no date poll: no event the Person may see
  (`:not_found`); the Person does not organize the event
  (`:not_an_organizer`); the event is a draft (`:not_published`), or no
  date poll was ever opened on it (`:no_poll`); the poll is not the event's
  current one, another having replaced it (`:poll_changed`); the server
  could not be
  reached, timed out, failed, gave up waiting for the request or limited
  the bot's rate (`:unavailable`); or it refused the request otherwise
  (`:rejected`).
  """
  @type close_date_poll_failure ::
          :not_found
          | :not_an_organizer
          | :not_published
          | :no_poll
          | :poll_changed
          | :unavailable
          | :rejected

  @doc """
  Closes the date poll `date_poll_id` of the event `event_id` early, for the
  Person `person_id`, one of its organizers, choosing no date: the event
  stays picking a date. A poll closed already is answered as it is, the
  server recording nothing, and so is the poll of an event no longer
  picking a date, which may still be open. A poll that another one
  replaced is refused, the new one staying open. Returns the poll, or a coarse reason, the
  implementation having logged the whole cause. It is not tried again: an
  attempt whose answer was lost may have closed the poll, and the member
  who clicked is waiting.
  """
  @callback close_date_poll(
              event_id :: String.t(),
              date_poll_id :: String.t(),
              person_id :: String.t()
            ) ::
              {:ok, DatePoll.t()} | {:error, close_date_poll_failure()}

  @typedoc """
  Why the server did not pick the date: no event the Person may see
  (`:not_found`); the Person does not organize the event
  (`:not_an_organizer`); the event is a draft (`:not_published`), no date
  poll was ever opened on it (`:no_poll`), its date is fixed already
  (`:already_scheduled`), it took place, is settling up or done
  (`:already_took_place`), or it is cancelled (`:already_cancelled`); the
  date option's start has passed (`:option_passed`); the date option is not
  one of the event's current poll, another poll having replaced the one it
  was picked from (`:poll_changed`); the server could not be reached, timed
  out, failed, gave up waiting for the request or limited the bot's rate
  (`:unavailable`); or it refused the request otherwise (`:rejected`).
  """
  @type pick_date_failure ::
          :not_found
          | :not_an_organizer
          | :not_published
          | :no_poll
          | :already_scheduled
          | :already_took_place
          | :already_cancelled
          | :option_passed
          | :poll_changed
          | :unavailable
          | :rejected

  @doc """
  Picks the date option `option_id` of the event `event_id`'s current date
  poll as its date, for the Person `person_id`, one of its organizers,
  fixing it for good: the event is scheduled, and its poll closed if it was
  open. Returns the event as the server stored it, or a coarse reason, the
  implementation having logged the whole cause. It is not tried again: a
  pick that reached the server is refused as scheduled already the second
  time.
  """
  @callback pick_date(
              event_id :: String.t(),
              option_id :: String.t(),
              person_id :: String.t()
            ) ::
              {:ok, Event.t()} | {:error, pick_date_failure()}

  @typedoc """
  Who sets the date, and the date: the acting Person, and the schedule as
  the Set date form reads it (`t:Bot.Discord.Domain.DraftEventForm.schedule/0`).
  Only the event's organizers set it, whatever their role in its Discord
  server, so the Discord server the member acts in does not go with it.
  """
  @type set_date_request :: %{person_id: String.t(), schedule: DraftEventForm.schedule()}

  @typedoc """
  Why the server did not set the date: no event the Person may see
  (`:not_found`); the Person does not organize the event
  (`:not_an_organizer`); the event is a draft (`:not_published`), its
  date is fixed already (`:already_scheduled`), it took place, is
  settling up or done (`:already_took_place`), or it is cancelled
  (`:already_cancelled`); the time zone is one the server does not know
  (`:unknown_time_zone`); the server refused the start, with its words
  (`{:refused_start, why}`: in the past, or skipped by the zone's clocks);
  the server could not be reached, timed out, failed, gave up waiting for
  the request or limited the bot's rate (`:unavailable`); or it refused
  the request otherwise (`:rejected`).
  """
  @type set_date_failure ::
          :not_found
          | :not_an_organizer
          | :not_published
          | :already_scheduled
          | :already_took_place
          | :already_cancelled
          | :unknown_time_zone
          | {:refused_start, String.t()}
          | :unavailable
          | :rejected

  @doc """
  Sets the date of the event `event_id`, fixing it for good: the event is
  scheduled. Returns the event as the server stored it, or a coarse
  reason, the implementation having logged the whole cause. It is not
  tried again: a set date that reached the server is refused as
  scheduled already the second time.
  """
  @callback set_date(event_id :: String.t(), set_date_request()) ::
              {:ok, Event.t()} | {:error, set_date_failure()}

  @typedoc """
  Who reschedules the event, and the new date: the acting Person, and the
  schedule as the Reschedule form reads it, the Set date form's fields
  (`t:Bot.Discord.Domain.DraftEventForm.schedule/0`). Only the event's
  organizers reschedule it, whatever their role in its Discord server, so
  the Discord server the member acts in does not go with it.
  """
  @type reschedule_request :: %{person_id: String.t(), schedule: DraftEventForm.schedule()}

  @typedoc """
  Why the server did not reschedule the event: no event the Person may
  see (`:not_found`); the Person does not organize the event
  (`:not_an_organizer`); the event is a draft (`:not_published`), its
  date is not set yet (`:not_scheduled`: it gauges interest or picks a
  date, and Set date sets it), it took place, is settling up or done
  (`:already_took_place`), or it is cancelled (`:already_cancelled`);
  the time zone is one the server does not know (`:unknown_time_zone`);
  the server refused the start, with its words (`{:refused_start, why}`);
  the server could not be reached, timed out, failed, gave up waiting for
  the request or limited the bot's rate (`:unavailable`); or it refused
  the request otherwise (`:rejected`).
  """
  @type reschedule_failure ::
          :not_found
          | :not_an_organizer
          | :not_published
          | :not_scheduled
          | :already_took_place
          | :already_cancelled
          | :unknown_time_zone
          | {:refused_start, String.t()}
          | :unavailable
          | :rejected

  @doc """
  Reschedules the event `event_id`, moving its date: the event stays
  scheduled with the new date, and every participant Going is Interested
  again. Returns the event as the server stored it, or a coarse reason,
  the implementation having logged the whole cause. It is not tried
  again: a reschedule may have reached the server, and a retry could land
  after a newer one; the date it already has would answer it harmlessly,
  but another organizer's later date would not.
  """
  @callback reschedule_event(event_id :: String.t(), reschedule_request()) ::
              {:ok, Event.t()} | {:error, reschedule_failure()}

  @typedoc """
  Why the server did not record the Person's interest: no event the
  Person may see (`:not_found`); the event is a draft its organizer sees
  (`:not_published`); it took place, is settling up, done or cancelled
  (`:no_longer_open`); the server could not be reached, timed out,
  failed, gave up waiting for the request or limited the bot's rate
  (`:unavailable`), the call never being tried again, since a retry of one
  the server committed could undo a newer answer; or it refused the
  request otherwise (`:rejected`).
  """
  @type declare_interest_failure ::
          :not_found | :not_published | :no_longer_open | :unavailable | :rejected

  @doc """
  Declares the interest of the Person `person_id` in the event
  `event_id`, which puts them on its roster, Interested, a Going or
  Declined participant included. A Person already Interested is answered
  the same, the server recording nothing. Returns
  `:ok`, or a coarse reason, the implementation having logged the whole
  cause. Interest is the Person's own, whatever their role in the event's
  Discord server, so the Discord server the member acts in does not go
  with it.
  """
  @callback declare_interest(event_id :: String.t(), person_id :: String.t()) ::
              :ok | {:error, declare_interest_failure()}

  @typedoc """
  Why the server did not record the participant Going: no event the Person
  may see (`:not_found`); the event is a draft its organizer sees
  (`:not_published`); it took place, is settling up, done or cancelled
  (`:no_longer_open`); it gauges interest or picks a date, not scheduled
  yet (`:not_scheduled`); the Going was drawn for a date the event no
  longer has (`:date_changed`); the Person is not on its roster, never
  having clicked Interested or having declined since (`:not_on_roster`); the
  server could not be reached, timed out, failed, gave up waiting for the
  request or limited the bot's rate (`:unavailable`); or it refused the
  request otherwise (`:rejected`).
  """
  @type confirm_attendance_failure ::
          :not_found
          | :not_published
          | :no_longer_open
          | :not_scheduled
          | :date_changed
          | :not_on_roster
          | :unavailable
          | :rejected

  @doc """
  Confirms the attendance of the Person `person_id` at the event
  `event_id`, which makes them, a participant on its roster, Going, for
  the date numbered `drawn_for`, the event's `schedule_event_version`
  when the Going clicked was drawn, or nil for a button drawn with no
  number (posted before the server numbered dates, or for an event
  scheduled before it did), which the server takes for the date the
  event has only while publishing set it, and refuses as the date
  changed once a date set or a reschedule changed it. A participant already Going is answered the same, the server
  recording nothing. Returns `:ok`, or a coarse reason, the
  implementation having logged the whole cause. Going is the
  participant's own, whatever their role in the event's Discord server,
  so the Discord server the member acts in does not go with it.
  """
  @callback confirm_attendance(
              event_id :: String.t(),
              person_id :: String.t(),
              drawn_for :: pos_integer() | nil
            ) :: :ok | {:error, confirm_attendance_failure()}

  @typedoc """
  Why the server did not record the Person Declined: no event the Person
  may see (`:not_found`); the event is a draft its organizer sees
  (`:not_published`); it took place, is settling up, done or cancelled
  (`:no_longer_open`); the Can't make it was drawn for a date the event
  no longer has (`:date_changed`); the Person withdrew from it, and comes
  back with Interested rather than Can't make it (`:withdrawn`); the
  server could
  not be reached, timed out, failed, gave up waiting for the request or
  limited the bot's rate (`:unavailable`); or it refused the request
  otherwise (`:rejected`).
  """
  @type decline_participation_failure ::
          :not_found
          | :not_published
          | :no_longer_open
          | :date_changed
          | :withdrawn
          | :unavailable
          | :rejected

  @doc """
  Declines the participation of the Person `person_id` in the event
  `event_id`, Can't make it, which makes them Declined, off its roster,
  whether or not they had a participation, for the date numbered
  `drawn_for`, the event's `schedule_event_version` when the Can't make
  it clicked was drawn, or nil for a button drawn with no number (posted
  before the server numbered dates, or for an event not scheduled), which
  the server takes only while the event's date is the one publishing set,
  or none is fixed, and refuses as the date changed once a date set or a
  reschedule changed it. A Person already Declined is
  answered the same, the server recording nothing. Returns `:ok`, or a
  coarse reason, the implementation having logged the whole cause.
  Declining is the Person's own, whatever their role in the event's
  Discord server, so the Discord server the member acts in does not go
  with it.
  """
  @callback decline_participation(
              event_id :: String.t(),
              person_id :: String.t(),
              drawn_for :: pos_integer() | nil
            ) :: :ok | {:error, decline_participation_failure()}

  @typedoc """
  A ballot as the Dates tab's dropdown casts it: the voting Person, and
  their answer to every date option the dropdown was drawn with, by its
  ID: yes for one selected, no for the others.
  """
  @type vote_request :: %{
          person_id: String.t(),
          answers: [{option_id :: String.t(), DatePoll.answer()}]
        }

  @typedoc """
  Why the server did not take a vote, recording nothing: no event the
  Person may see (`:not_found`); a draft (`:not_published`); an event that
  took place, is settling up, done or cancelled (`:no_longer_open`); no
  poll ever opened on it (`:no_poll`); its current poll closed, the event
  picking a date or scheduled since (`:poll_closed`); a Person not on its
  roster (`:not_on_roster`); a ballot that is not the current poll's, from
  a dropdown drawn for a poll replaced since (`:poll_changed`); the server
  could not be reached, timed out, failed, gave up waiting for the request
  or limited the bot's rate (`:unavailable`); or it refused the request
  otherwise (`:rejected`).
  """
  @type vote_failure ::
          :not_found
          | :not_published
          | :no_longer_open
          | :no_poll
          | :poll_closed
          | :not_on_roster
          | :poll_changed
          | :unavailable
          | :rejected

  @doc """
  Casts the ballot `request` describes in the current date poll of the
  event `event_id`, replacing whole the one its Person cast before.
  Returns the poll with it, as `c:get_date_poll/2` reads it, or a coarse
  reason, the implementation having logged the whole cause.
  """
  @callback vote_on_date_poll(event_id :: String.t(), vote_request()) ::
              {:ok, DatePoll.t()} | {:error, vote_failure()}

  @typedoc """
  Why the server did not record the participant Withdrawn: no event the
  Person may see (`:not_found`); the event is a draft its organizer sees
  (`:not_published`); it took place, is settling up, done or cancelled
  (`:no_longer_open`); the Person is not on its roster, with no
  participation or having declined (`:not_on_roster`); the server could
  not be reached, timed out, failed, gave up waiting for the request or
  limited the bot's rate (`:unavailable`); or it refused the request
  otherwise (`:rejected`).
  """
  @type withdraw_participation_failure ::
          :not_found
          | :not_published
          | :no_longer_open
          | :not_on_roster
          | :unavailable
          | :rejected

  @doc """
  Withdraws the Person `person_id` from the event `event_id`, which makes
  them, a participant on its roster, Withdrawn, off it. A participant
  already Withdrawn is answered the same, the server recording nothing.
  Returns `:ok`, or a coarse reason, the implementation having logged the
  whole cause. Withdrawing is the participant's own, whatever their role
  in the event's Discord server, so the Discord server the member acts in
  does not go with it.
  """
  @callback withdraw_participation(event_id :: String.t(), person_id :: String.t()) ::
              :ok | {:error, withdraw_participation_failure()}

  @typedoc """
  Why the server did not record a forum post: another post is recorded
  already, or the event is still a draft (`:conflict`, which a read of the
  event tells apart); no such event (`:not_found`); or `:unavailable` and
  `:rejected`, as for a read.
  """
  @type record_failure :: :conflict | :not_found | :unavailable | :rejected

  @doc """
  Records `post_id`, the forum post the bot created for the published
  event `event_id`, the first post recorded winning: the same post again
  is answered as recorded. Returns the event with its post, or a coarse
  reason, the implementation having logged the whole cause.
  """
  @callback record_forum_post(event_id :: String.t(), post_id :: String.t()) ::
              {:ok, Event.t()} | {:error, record_failure()}

  @typedoc """
  What the form of a new event is prefilled with: the IANA time zone the
  server suggests for the member, or nil when it suggests none; and
  whether the Discord server has a forum channel, which a Discord server
  admin sets with `/setup` (false outside any): without one, the server
  drafts nothing there, so the form is not worth opening.
  """
  @type new_event_defaults :: %{time_zone: String.t() | nil, forum_channel?: boolean()}

  @doc """
  Reads what the form of a new event is prefilled with for the Discord
  user `user_id` in the Discord server `server_id` (nil outside any). The
  server registers nobody for it, so it can come before the Person is
  resolved. The implementation waits briefly, since the form must reach
  Discord within its 3 seconds, and logs a failure.
  """
  @callback new_event_defaults(user_id :: String.t(), server_id :: String.t() | nil) ::
              {:ok, new_event_defaults()} | {:error, reason :: term()}

  @typedoc """
  What drafting again from a draft takes from it: its mode, which picks
  the form, and what that form is prefilled with, its title, description,
  duration in minutes and IANA time zone, the last two nil for a draft
  with no date. Never a start: the draft's has passed, and the member
  types a new one.
  """
  @type draft_again_defaults :: %{
          title: String.t(),
          description: String.t(),
          mode: DraftEventForm.mode(),
          duration_minutes: pos_integer() | nil,
          time_zone: String.t() | nil
        }

  @typedoc """
  Why the server did not say what drafting again prefills: no Person
  behind the Discord account, no event with the ID, or a draft the Person
  does not organize, which the server does not tell apart (`:not_found`);
  the event is no longer a draft, already published or cancelled
  (`:not_a_draft`); or `:unavailable` and `:rejected`, as for a read.
  """
  @type draft_again_failure :: :not_found | :not_a_draft | :unavailable | :rejected

  @doc """
  Reads what the form of a new event is prefilled with when the Discord
  user `user_id` drafts again from the draft `event_id`. The server
  registers nobody for it, so it can come before the Person is resolved.
  The implementation waits briefly, since the form must reach Discord
  within its 3 seconds. Returns the defaults, or a coarse reason, the
  implementation having logged the whole cause.
  """
  @callback draft_again_defaults(user_id :: String.t(), event_id :: String.t()) ::
              {:ok, draft_again_defaults()} | {:error, draft_again_failure()}
end
