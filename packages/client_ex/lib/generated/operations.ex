defmodule Janus.Client.Operations do
  @moduledoc """
  Provides API endpoints related to operations
  """

  @default_client Janus.Client.Client

  @doc """
  Cancel an event before it took place, so that everyone knows it is off

  Both clients may call it: the bot for the Person its interaction resolved, the web app for the Person of its signed-in session. Only an organizer of the event may cancel it: being Discord server admin of its Discord server makes nobody an organizer. Cancelled is reachable from any status before Took place, a draft included. Its date poll, if it is open, is closed with it: DatePollClosed (reason cancel) is recorded, then EventCancelled, in one transaction. From EventCancelled the bot draws the event's forum post as cancelled: tagged Cancelled, closed and locked. An event cancelled already is answered as it is, and nothing more is recorded, so a retried request reads as the first one did. A cancel given only while the event is a draft (only_while_draft), as the bot sends for the confirmation it drew for a draft, is refused once the event was published, recording nothing, even when the publish commits while the cancel runs.

  ## Request Body

  **Content Types**: `application/json`

  The Person cancelling the event
  """
  @spec cancel_event(
          event_id :: String.t(),
          body :: Janus.Client.CancelEventRequest.t(),
          opts :: keyword
        ) :: {:ok, Janus.Client.Event.t()} | {:error, Janus.Client.Error.t()}
  def cancel_event(event_id, body, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [event_id: event_id, body: body],
      call: {Janus.Client.Operations, :cancel_event},
      url: "/api/events/#{event_id}/cancel",
      body: body,
      method: :post,
      request: [{"application/json", {Janus.Client.CancelEventRequest, :t}}],
      response: [
        {200, {Janus.Client.Event, :t}},
        {400, {Janus.Client.ErrorResponse, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {403, {Janus.Client.ErrorResponse, :t}},
        {404, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {409, {Janus.Client.CancelEventConflict, :t}},
        {413, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Claim a one-time effect of a domain event before doing it

  A one-time effect, such as the bot's confirm request, must be done once per domain event even when two runs handle that domain event at once (two bots of an overlapping deploy, both live on the stream). A run claims it first, with one statement, so two claims at once never both take it.

  ## Request Body

  **Content Types**: `application/json`

  The effect, the domain event it is of, the run and its lease
  """
  @spec claim_one_time_effect(
          consumer :: String.t(),
          body :: Janus.Client.ClaimOneTimeEffectRequest.t(),
          opts :: keyword
        ) :: {:ok, Janus.Client.ClaimOneTimeEffectResponse.t()} | {:error, Janus.Client.Error.t()}
  def claim_one_time_effect(consumer, body, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [consumer: consumer, body: body],
      call: {Janus.Client.Operations, :claim_one_time_effect},
      url: "/api/domain-events/consumers/#{consumer}/one-time-effects/claims",
      body: body,
      method: :post,
      request: [{"application/json", {Janus.Client.ClaimOneTimeEffectRequest, :t}}],
      response: [
        {200, {Janus.Client.ClaimOneTimeEffectResponse, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {403, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {413, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Close an event's open date poll early, once and for good, without picking a date

  Both clients may call it: the bot for the Person its interaction resolved, the web app for the Person of its signed-in session. The request names the poll the Person saw (date_poll_id): once another one replaced it, the close is refused (poll_changed), since a poll closes for good. Only an organizer of the event may close its poll: being Discord server admin of its Discord server makes nobody an organizer. The poll is closed for good and takes no vote afterwards; the event stays picking a date and waits for its organizers, who pick one of the poll's date options (pickDate), set any date (setDate) or open a new poll (openDatePoll). It records DatePollClosed with the reason organizer, from which the bot redraws the status card with the final tally and no Vote button; the organizers get no poll-closed notice, since one of them closed it. A poll closed already, by anything, records nothing and is answered as it is, so a second click is harmless. So is, recording nothing, the poll of an event no longer picking a date, open if a set date or a cancel left it so. A close that another write overtakes is decided again on the poll stored then.

  ## Request Body

  **Content Types**: `application/json`

  The Person closing the poll, and the poll
  """
  @spec close_date_poll(
          event_id :: String.t(),
          body :: Janus.Client.CloseDatePollRequest.t(),
          opts :: keyword
        ) :: {:ok, Janus.Client.DatePoll.t()} | {:error, Janus.Client.Error.t()}
  def close_date_poll(event_id, body, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [event_id: event_id, body: body],
      call: {Janus.Client.Operations, :close_date_poll},
      url: "/api/events/#{event_id}/date-poll/close",
      body: body,
      method: :post,
      request: [{"application/json", {Janus.Client.CloseDatePollRequest, :t}}],
      response: [
        {200, {Janus.Client.DatePoll, :t}},
        {400, {Janus.Client.ErrorResponse, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {403, {Janus.Client.ErrorResponse, :t}},
        {404, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {409, {Janus.Client.CloseDatePollConflict, :t}},
        {413, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Record a claimed one-time effect of a domain event as done whole

  The run that claimed the effect did all of it: every later claim of it answers completed, so no run does any of it again, however late. A run completes an effect only after it claimed it; when the effect has no claim, or is completed already, nothing changes.

  ## Request Body

  **Content Types**: `application/json`

  The effect and the domain event it is of
  """
  @spec complete_one_time_effect(
          consumer :: String.t(),
          body :: Janus.Client.CompleteOneTimeEffectRequest.t(),
          opts :: keyword
        ) :: :ok | {:error, Janus.Client.Error.t()}
  def complete_one_time_effect(consumer, body, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [consumer: consumer, body: body],
      call: {Janus.Client.Operations, :complete_one_time_effect},
      url: "/api/domain-events/consumers/#{consumer}/one-time-effects/completions",
      body: body,
      method: :post,
      request: [{"application/json", {Janus.Client.CompleteOneTimeEffectRequest, :t}}],
      response: [
        {204, :null},
        {401, {Janus.Client.ErrorResponse, :t}},
        {403, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {413, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Confirm attendance at a scheduled event, a participant on its roster becoming Going

  Both clients may call it: the bot for the Person its interaction resolved (the status card's Going button), the web app for the Person of its signed-in session. Only a participant on the event's roster confirms: anyone joins it as Interested first, a participant who declined included. It records AttendanceConfirmed, then RosterChanged, from which the bot redraws the event's status card with the new counts. A participant already Going is answered the same, and nothing more is recorded, so a repeat click reads as the first one did, whatever its expected_schedule_event_version: a reschedule turns everyone Going back to Interested, so one Going now confirmed the current date. No event holds the settings for accepting new attendees or a maximum headcount yet, so neither refuses Going.

  ## Request Body

  **Content Types**: `application/json`

  The participant confirming attendance
  """
  @spec confirm_attendance(
          event_id :: String.t(),
          body :: Janus.Client.ConfirmAttendanceRequest.t(),
          opts :: keyword
        ) :: {:ok, Janus.Client.Participation.t()} | {:error, Janus.Client.Error.t()}
  def confirm_attendance(event_id, body, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [event_id: event_id, body: body],
      call: {Janus.Client.Operations, :confirm_attendance},
      url: "/api/events/#{event_id}/confirm-attendance",
      body: body,
      method: :post,
      request: [{"application/json", {Janus.Client.ConfirmAttendanceRequest, :t}}],
      response: [
        {200, {Janus.Client.Participation, :t}},
        {400, {Janus.Client.ErrorResponse, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {404, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {409, {Janus.Client.ConfirmAttendanceConflict, :t}},
        {413, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Declare interest in a published event, joining its roster as Interested

  Both clients may call it: the bot for the Person its interaction resolved (the status card's Interested button), the web app for the Person of its signed-in session. It records InterestDeclared, then RosterChanged, from which the bot redraws the event's status card with the new counts. A participant Going is Interested again, since Interested is an RSVP answer too, and a participant Declined comes back to the roster Interested, as anyone joins; both record the same. A Person already Interested is answered the same, and nothing more is recorded, so a repeat click reads as the first one did.

  ## Request Body

  **Content Types**: `application/json`

  The Person declaring interest
  """
  @spec declare_interest(
          event_id :: String.t(),
          body :: Janus.Client.DeclareInterestRequest.t(),
          opts :: keyword
        ) :: {:ok, Janus.Client.Participation.t()} | {:error, Janus.Client.Error.t()}
  def declare_interest(event_id, body, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [event_id: event_id, body: body],
      call: {Janus.Client.Operations, :declare_interest},
      url: "/api/events/#{event_id}/declare-interest",
      body: body,
      method: :post,
      request: [{"application/json", {Janus.Client.DeclareInterestRequest, :t}}],
      response: [
        {200, {Janus.Client.Participation, :t}},
        {400, {Janus.Client.ErrorResponse, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {404, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {409, {Janus.Client.DeclareInterestConflict, :t}},
        {413, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Decline a published event, Can't make it, the Person becoming Declined

  Both clients may call it: the bot for the Person its interaction resolved (the status card's Can't make it button), the web app for the Person of its signed-in session. Anyone who may see the event may decline, whether or not they have a participation in it. It records ParticipationDeclined, then, for a participant who was on the roster (Interested or Going), RosterChanged; a Person with no participation never was on the roster, and only ParticipationDeclined is recorded. The bot redraws the event's status card with the new counts from either. A Person already Declined is answered the same, and nothing more is recorded, so a repeat click reads as the first one did, whatever its expected_schedule_event_version. A Declined participant comes back by declaring interest (declareInterest), as anyone joins; confirmAttendance refuses them as not on the roster. A participant who withdrew (withdrawParticipation) cannot decline: Declined would let them skip the rule that they come back on their own only while the event accepts new attendees, and would lose that they withdrew.

  ## Request Body

  **Content Types**: `application/json`

  The Person declining
  """
  @spec decline_participation(
          event_id :: String.t(),
          body :: Janus.Client.DeclineParticipationRequest.t(),
          opts :: keyword
        ) :: {:ok, Janus.Client.Participation.t()} | {:error, Janus.Client.Error.t()}
  def decline_participation(event_id, body, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [event_id: event_id, body: body],
      call: {Janus.Client.Operations, :decline_participation},
      url: "/api/events/#{event_id}/decline-participation",
      body: body,
      method: :post,
      request: [{"application/json", {Janus.Client.DeclineParticipationRequest, :t}}],
      response: [
        {200, {Janus.Client.Participation, :t}},
        {400, {Janus.Client.ErrorResponse, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {404, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {409, {Janus.Client.DeclineParticipationConflict, :t}},
        {413, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Draft an event, with a fixed date or as a call for interest, private to its organizers until it is published

  Only the bot may call it: an event belongs to the Discord server whose forum it is posted in, so the request states that Discord server (server), which only the bot may state. The mode states how the event starts: a fixed date, which needs its schedule and publishing makes scheduled, or a call for interest, with a tentative date or none (a null schedule), which publishing makes gauge interest. A request that states no mode is in the mode its schedule states. A request drafted again from a draft names it (drafted_again_from), and the new draft gets the place that draft holds.

  ## Request Body

  **Content Types**: `application/json`

  The event to draft, and the Person drafting it
  """
  @spec draft_event(body :: Janus.Client.DraftEventRequest.t(), opts :: keyword) ::
          {:ok, Janus.Client.Event.t()} | {:error, Janus.Client.Error.t()}
  def draft_event(body, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [body: body],
      call: {Janus.Client.Operations, :draft_event},
      url: "/api/events",
      body: body,
      method: :post,
      request: [{"application/json", {Janus.Client.DraftEventRequest, :t}}],
      response: [
        {201, {Janus.Client.Event, :t}},
        {400, {Janus.Client.ErrorResponse, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {403, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {409, {Janus.Client.DraftEventConflict, :t}},
        {413, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Find the events of a Discord server whose title contains a name, as a Discord member may see them

  Only the bot may call it: it names Discord IDs. The bot suggests the events it answers as a member types an event's name in /event view, an autocomplete Discord sends on each keystroke and takes an answer to within 3 seconds, before and without the member's Person being resolved: it registers nobody. It answers at most 25 events, as Discord takes at most 25 suggestions, newest drafted first, by the visibility getEvent applies: every published event, whatever its status, and the drafts, cancelled ones included, the member's Person organizes; a Discord user with no Person yet sees published events only.

  ## Options

    * `name`: What the event's title must contain, whatever its case, without the whitespace around it. The like wildcards % and _ and the backslash match only themselves. Empty, or left out, every event matches. At most 100 characters, as a title holds, and no NUL character, which no title holds. The server counts the 100 in graphemes, as it counts a title, while JSON Schema counts code points, which are never fewer, so a client that keeps within 100 code points is always accepted.

  """
  @spec find_events_by_name(
          discord_user_id :: String.t(),
          discord_server_id :: String.t(),
          opts :: keyword
        ) :: {:ok, [Janus.Client.EventListEntry.t()]} | {:error, Janus.Client.Error.t()}
  def find_events_by_name(discord_user_id, discord_server_id, opts \\ []) do
    client = opts[:client] || @default_client
    query = Keyword.take(opts, [:name])

    client.request(%{
      args: [discord_user_id: discord_user_id, discord_server_id: discord_server_id],
      call: {Janus.Client.Operations, :find_events_by_name},
      url: "/api/persons/discord/#{discord_user_id}/discord-servers/#{discord_server_id}/events",
      method: :get,
      query: query,
      response: [
        {200, [{Janus.Client.EventListEntry, :t}]},
        {401, {Janus.Client.ErrorResponse, :t}},
        {403, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Freeze an Event after a critical handler of the consumer failed on its stream message

  A critical handler is one with a one-time effect that later handlers depend on, such as a direct message. When one fails on a domain event about an Event, the consumer holds back that Event's stream messages, from this one on, until it is handled. The server, in one transaction, finds or creates the Event's frozen record for the consumer (one an overlapping consumer created is reused), parks the stream message as a held parked stream message of it, and saves the consumer's checkpoint at its position, so the consumer moves past it without saving again. The server then retries the frozen Event's head (its lowest held stream message) with a growing delay, through the same `event: replay` messages as a parked stream message's replay, and resumes the Event once every held stream message is handled.

  ## Request Body

  **Content Types**: `application/json`

  The stream message a critical handler failed on, its Event and why
  """
  @spec freeze_event(
          consumer :: String.t(),
          body :: Janus.Client.FreezeEventRequest.t(),
          opts :: keyword
        ) :: {:ok, Janus.Client.FreezeEventResponse.t()} | {:error, Janus.Client.Error.t()}
  def freeze_event(consumer, body, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [consumer: consumer, body: body],
      call: {Janus.Client.Operations, :freeze_event},
      url: "/api/domain-events/consumers/#{consumer}/frozen-events",
      body: body,
      method: :post,
      request: [{"application/json", {Janus.Client.FreezeEventRequest, :t}}],
      response: [
        {200, {Janus.Client.FreezeEventResponse, :t}},
        {400, {Janus.Client.ErrorResponse, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {403, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {413, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}},
        {503, {Janus.Client.ErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Read the checkpoint a consumer of the domain event stream saved
  """
  @spec get_consumer_position(consumer :: String.t(), opts :: keyword) ::
          {:ok, Janus.Client.ConsumerPositionResponse.t()} | {:error, Janus.Client.Error.t()}
  def get_consumer_position(consumer, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [consumer: consumer],
      call: {Janus.Client.Operations, :get_consumer_position},
      url: "/api/domain-events/consumers/#{consumer}/position",
      method: :get,
      response: [
        {200, {Janus.Client.ConsumerPositionResponse, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {403, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Read an event's current date poll as the acting Person may see it, or as a reader acting for no Person

  Both clients may call it: the bot for the Person its interaction resolved (the Dates tab, the Pick date dropdown), or for no Person from its domain event handlers, which draw the status card's tally with no actor; the web app for the Person of its signed-in session. It answers the event's current poll, the one opened last, open or closed, whatever the event's status since: a scheduled or cancelled event still answers the poll it had. Ballots are public to everyone who may see the event.

  ## Options

    * `acting_person_id`: The internal ID of the Person reading the poll (PersonId, never a Discord ID), whose ballot own_ballot answers: a draft is private to its organizers. Absent for a reader acting for no Person, such as the bot's domain event handlers, who sees published events only and has no ballot.

  """
  @spec get_date_poll(event_id :: String.t(), opts :: keyword) ::
          {:ok, Janus.Client.DatePoll.t()} | {:error, Janus.Client.Error.t()}
  def get_date_poll(event_id, opts \\ []) do
    client = opts[:client] || @default_client
    query = Keyword.take(opts, [:acting_person_id])

    client.request(%{
      args: [event_id: event_id],
      call: {Janus.Client.Operations, :get_date_poll},
      url: "/api/events/#{event_id}/date-poll",
      method: :get,
      query: query,
      response: [
        {200, {Janus.Client.DatePoll, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {404, {Janus.Client.DatePollNotFound, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Read what the form of a new event is prefilled with when a Discord member drafts again from a draft

  Only the bot may call it: it names Discord IDs. A draft whose start has passed cannot be published, and its start cannot be changed yet, so its organizer drafts a new event from it. The bot reads this before it opens the form, which is the first answer to a click and must leave within Discord's 3 seconds, so before the member's Person is resolved: it registers nobody.
  """
  @spec get_draft_again_defaults(
          discord_user_id :: String.t(),
          event_id :: String.t(),
          opts :: keyword
        ) :: {:ok, Janus.Client.DraftAgainDefaults.t()} | {:error, Janus.Client.Error.t()}
  def get_draft_again_defaults(discord_user_id, event_id, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [discord_user_id: discord_user_id, event_id: event_id],
      call: {Janus.Client.Operations, :get_draft_again_defaults},
      url: "/api/persons/discord/#{discord_user_id}/events/#{event_id}/draft-again-defaults",
      method: :get,
      response: [
        {200, {Janus.Client.DraftAgainDefaults, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {403, {Janus.Client.ErrorResponse, :t}},
        {404, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {409, {Janus.Client.DraftAgainDefaultsConflict, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Read an event as the acting Person may see it, or as a reader acting for no Person

  Both clients may call it: the bot for the Person its interaction resolved, or for no Person from its domain event handlers, which render current state with no actor; the web app for the Person of its signed-in session. A reader acting for no Person sees published events only.

  ## Options

    * `acting_person_id`: The internal ID of the Person reading the event (PersonId, never a Discord ID): a draft is private to its organizers. Absent for a reader acting for no Person, such as the bot's domain event handlers, who sees published events only.

  """
  @spec get_event(event_id :: String.t(), opts :: keyword) ::
          {:ok, Janus.Client.Event.t()} | {:error, Janus.Client.Error.t()}
  def get_event(event_id, opts \\ []) do
    client = opts[:client] || @default_client
    query = Keyword.take(opts, [:acting_person_id])

    client.request(%{
      args: [event_id: event_id],
      call: {Janus.Client.Operations, :get_event},
      url: "/api/events/#{event_id}",
      method: :get,
      query: query,
      response: [
        {200, {Janus.Client.Event, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {404, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Read the roster of a published event, as a reader acting for no Person

  For a reader acting for no Person, such as the bot's domain event handlers, which render current state with no actor: the bot reads who is Interested now to ask them to confirm once an event's date is set. It names no Person, so it sees published events only, as getEvent does for such a reader; a Person reads the roster with their own status through getPersonalEventView.
  """
  @spec get_event_roster(event_id :: String.t(), opts :: keyword) ::
          {:ok, Janus.Client.EventRoster.t()} | {:error, Janus.Client.Error.t()}
  def get_event_roster(event_id, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [event_id: event_id],
      call: {Janus.Client.Operations, :get_event_roster},
      url: "/api/events/#{event_id}/roster",
      method: :get,
      response: [
        {200, {Janus.Client.EventRoster, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {404, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Read what the form of a new event is prefilled with for a Discord member

  Only the bot may call it: it names Discord IDs. The bot reads it before it opens the form, which is the first answer to a click or a command and must leave within Discord's 3 seconds, so before the member's Person is resolved: it registers nobody. It also says whether the Discord server has a forum channel, without which draftEvent refuses a draft, so the bot answers that rather than open a form filled in for nothing.

  ## Options

    * `discord_server_id`: The Discord server the member opens the form in, whose last drafted event gives the zone when their Person remembers none. Absent outside any server, as in a direct message.

  """
  @spec get_new_event_defaults(discord_user_id :: String.t(), opts :: keyword) ::
          {:ok, Janus.Client.NewEventDefaults.t()} | {:error, Janus.Client.Error.t()}
  def get_new_event_defaults(discord_user_id, opts \\ []) do
    client = opts[:client] || @default_client
    query = Keyword.take(opts, [:discord_server_id])

    client.request(%{
      args: [discord_user_id: discord_user_id],
      call: {Janus.Client.Operations, :get_new_event_defaults},
      url: "/api/persons/discord/#{discord_user_id}/new-event-defaults",
      method: :get,
      query: query,
      response: [
        {200, {Janus.Client.NewEventDefaults, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {403, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Read the Discord account linked to a Person

  Domain events and every context but Identity and Access name Persons by PersonId alone; a client that mentions a Person in Discord, or names one it cannot mention, reads their Discord account and display name here. The bot reads it when a Person declared interest, to make them follow the event's post, and when a participant withdrew, to name them to the organizers.
  """
  @spec get_person_discord_account(person_id :: String.t(), opts :: keyword) ::
          {:ok, Janus.Client.PersonDiscordAccount.t()} | {:error, Janus.Client.Error.t()}
  def get_person_discord_account(person_id, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [person_id: person_id],
      call: {Janus.Client.Operations, :get_person_discord_account},
      url: "/api/persons/#{person_id}/discord-account",
      method: :get,
      response: [
        {200, {Janus.Client.PersonDiscordAccount, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {404, {Janus.Client.PersonDiscordAccountNotFound, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Read the personal event view of the acting Person for an event

  Both clients may call it: the bot for the Person its interaction resolved (the status card's Details button), the web app for the Person of its signed-in session. Unlike getEvent, it is always for a Person, since it gives their own status. The event is found as getEvent finds it: a draft only its organizers see.

  ## Options

    * `acting_person_id`: The internal ID of the Person whose view it is (PersonId, never a Discord ID).

  """
  @spec get_personal_event_view(event_id :: String.t(), opts :: keyword) ::
          {:ok, Janus.Client.PersonalEventView.t()} | {:error, Janus.Client.Error.t()}
  def get_personal_event_view(event_id, opts \\ []) do
    client = opts[:client] || @default_client
    query = Keyword.take(opts, [:acting_person_id])

    client.request(%{
      args: [event_id: event_id],
      call: {Janus.Client.Operations, :get_personal_event_view},
      url: "/api/events/#{event_id}/personal-view",
      method: :get,
      query: query,
      response: [
        {200, {Janus.Client.PersonalEventView, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {404, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Hold back a stream message about an Event frozen for the consumer, or an early one

  The consumer holds back every stream message about an Event frozen for it, and every early one, rather than handle it, so that the Event's domain events are handled once, in the order the Event changed (their `event_version`), once its head is. It asks here for each such stream message: one about an Event it knows is frozen, or one the stream sent as `event: held` (see `streamDomainEvents`). The server, in one transaction with the Event's frozen record locked, parks it as a held parked stream message of the frozen Event (a position held for it already stays as it is) and saves the consumer's checkpoint at its position, answering held. When the Event is not frozen for the consumer, the server checks itself whether the stream message is early (a domain event of its Event with a lower `event_version` comes later in the stream), never taking the consumer's word for it: if so, it freezes the Event for order the same way and answers held, and the server replays the held stream messages in version order once the consumer reached the lower versions; if not, it changes nothing and answers not_frozen.

  ## Request Body

  **Content Types**: `application/json`

  The stream message to hold back and its Event
  """
  @spec hold_stream_message(
          consumer :: String.t(),
          body :: Janus.Client.HoldStreamMessageRequest.t(),
          opts :: keyword
        ) :: {:ok, Janus.Client.HoldStreamMessageResponse.t()} | {:error, Janus.Client.Error.t()}
  def hold_stream_message(consumer, body, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [consumer: consumer, body: body],
      call: {Janus.Client.Operations, :hold_stream_message},
      url: "/api/domain-events/consumers/#{consumer}/held",
      body: body,
      method: :post,
      request: [{"application/json", {Janus.Client.HoldStreamMessageRequest, :t}}],
      response: [
        {200, {Janus.Client.HoldStreamMessageResponse, :t}},
        {400, {Janus.Client.ErrorResponse, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {403, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {413, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}},
        {503, {Janus.Client.ErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  List the events of a Discord server as the acting Person may see them, a page at a time

  Both clients may call it: the bot for the Person its interaction resolved (/events), the web app for the Person of its signed-in session. It answers at most 25 events, newest drafted first, by the visibility getEvent applies: every published event, whatever its status, and the drafts, cancelled ones included, the acting Person organizes; each with the Person's own status in it. Without older_than or newer_than it answers the first page.

  ## Options

    * `acting_person_id`: The internal ID of the Person who reads the list (PersonId, never a Discord ID).
    * `older_than`: An EventId, the last of the page the client shows: the page answered is the 25 events drafted right before it, still newest first. Not with newer_than.
    * `newer_than`: An EventId, the first of the page the client shows: the page answered is the 25 events drafted right after it, still newest first. Not with older_than.

  """
  @spec list_events(discord_server_id :: String.t(), opts :: keyword) ::
          {:ok, Janus.Client.EventListPage.t()} | {:error, Janus.Client.Error.t()}
  def list_events(discord_server_id, opts \\ []) do
    client = opts[:client] || @default_client
    query = Keyword.take(opts, [:acting_person_id, :newer_than, :older_than])

    client.request(%{
      args: [discord_server_id: discord_server_id],
      call: {Janus.Client.Operations, :list_events},
      url: "/api/discord-servers/#{discord_server_id}/events",
      method: :get,
      query: query,
      response: [
        {200, {Janus.Client.EventListPage, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Open a date poll on an event gauging interest, or picking a date with its poll closed: the event is picking a date

  Both clients may call it: the bot for the Person its interaction resolved, the web app for the Person of its signed-in session. Only an organizer of the event may open a poll: being Discord server admin of its Discord server makes nobody an organizer. The poll opened is the event's current poll from then on: one closed with no date chosen is replaced, its ballots kept and counting for nothing. Opening clears the event's tentative date, the event having no schedule while it picks a date, and makes it picking a date. It records DatePollOpened, from which the bot draws the event's post with the date options, the deadline and the Vote button.

  ## Request Body

  **Content Types**: `application/json`

  The Person opening the poll, and the poll as they state it
  """
  @spec open_date_poll(
          event_id :: String.t(),
          body :: Janus.Client.OpenDatePollRequest.t(),
          opts :: keyword
        ) :: {:ok, Janus.Client.DatePoll.t()} | {:error, Janus.Client.Error.t()}
  def open_date_poll(event_id, body, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [event_id: event_id, body: body],
      call: {Janus.Client.Operations, :open_date_poll},
      url: "/api/events/#{event_id}/date-polls",
      body: body,
      method: :post,
      request: [{"application/json", {Janus.Client.OpenDatePollRequest, :t}}],
      response: [
        {201, {Janus.Client.DatePoll, :t}},
        {400, {Janus.Client.ErrorResponse, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {403, {Janus.Client.ErrorResponse, :t}},
        {404, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {409, {Janus.Client.OpenDatePollConflict, :t}},
        {413, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Pick one date option of an event's current date poll as its date, fixing it for good: the event is scheduled

  Both clients may call it: the bot for the Person its interaction resolved, the web app for the Person of its signed-in session. Only an organizer of the event may pick its date: being Discord server admin of its Discord server makes nobody an organizer. Any date option of the current poll may be picked, whatever the tally says and whether or not anyone voted, while the poll is open, which closes it, or once it is closed. The event becomes scheduled with the date option's start and the poll's duration and time zone. It records DatePollClosed with the reason pick when the poll was open, then DateChosen, then EventScheduled, from which the bot draws the event's post as scheduled and asks everyone interested to confirm, as after a set date. A second pick of the same event is refused as already scheduled.

  ## Request Body

  **Content Types**: `application/json`

  The Person picking the date, and the date option they pick
  """
  @spec pick_date(
          event_id :: String.t(),
          body :: Janus.Client.PickDateRequest.t(),
          opts :: keyword
        ) :: {:ok, Janus.Client.Event.t()} | {:error, Janus.Client.Error.t()}
  def pick_date(event_id, body, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [event_id: event_id, body: body],
      call: {Janus.Client.Operations, :pick_date},
      url: "/api/events/#{event_id}/date-poll/pick",
      body: body,
      method: :post,
      request: [{"application/json", {Janus.Client.PickDateRequest, :t}}],
      response: [
        {200, {Janus.Client.Event, :t}},
        {400, {Janus.Client.ErrorResponse, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {403, {Janus.Client.ErrorResponse, :t}},
        {404, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {409, {Janus.Client.PickDateConflict, :t}},
        {413, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}},
        {501, {Janus.Client.ErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Check that the server answers
  """
  @spec ping(opts :: keyword) ::
          {:ok, Janus.Client.PingResponse.t()} | {:error, Janus.Client.Error.t()}
  def ping(opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [],
      call: {Janus.Client.Operations, :ping},
      url: "/api/ping",
      method: :get,
      response: [
        {200, {Janus.Client.PingResponse, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Publish a draft event, so that the bot posts it in the Discord server's forum

  Both clients may call it: the bot for the Person its interaction resolved, the web app for the Person of its signed-in session. Only an organizer of the event may publish it: being Discord server admin of its Discord server makes nobody an organizer. Publishing fixes the forum channel the Discord server has now as the event's (forum_post), for good, and records EventPublished, from which the bot creates the forum post. A draft whose start has passed is refused, as drafting refuses such a start; a draft with no start is not.

  ## Request Body

  **Content Types**: `application/json`

  The Person publishing the event
  """
  @spec publish_event(
          event_id :: String.t(),
          body :: Janus.Client.PublishEventRequest.t(),
          opts :: keyword
        ) :: {:ok, Janus.Client.Event.t()} | {:error, Janus.Client.Error.t()}
  def publish_event(event_id, body, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [event_id: event_id, body: body],
      call: {Janus.Client.Operations, :publish_event},
      url: "/api/events/#{event_id}/publish",
      body: body,
      method: :post,
      request: [{"application/json", {Janus.Client.PublishEventRequest, :t}}],
      response: [
        {200, {Janus.Client.Event, :t}},
        {400, {Janus.Client.ErrorResponse, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {404, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {409, {Janus.Client.PublishEventConflict, :t}},
        {413, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Record the forum post the bot created for a published event

  The first post recorded wins: the same post again changes nothing, another is refused. Nothing reacts to it, so no domain event is recorded.

  ## Request Body

  **Content Types**: `application/json`

  The forum post the bot created
  """
  @spec record_event_forum_post(
          event_id :: String.t(),
          body :: Janus.Client.RecordEventForumPostRequest.t(),
          opts :: keyword
        ) :: {:ok, Janus.Client.Event.t()} | {:error, Janus.Client.Error.t()}
  def record_event_forum_post(event_id, body, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [event_id: event_id, body: body],
      call: {Janus.Client.Operations, :record_event_forum_post},
      url: "/api/events/#{event_id}/forum-post",
      body: body,
      method: :put,
      request: [{"application/json", {Janus.Client.RecordEventForumPostRequest, :t}}],
      response: [
        {200, {Janus.Client.Event, :t}},
        {400, {Janus.Client.ErrorResponse, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {403, {Janus.Client.ErrorResponse, :t}},
        {404, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {409, {Janus.Client.ErrorResponse, :t}},
        {413, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Report how the replay of a parked stream message went

  A Janus admin asked for the replay of a parked stream message, and the consumer's stream sent it as an `event: replay` message (see `streamDomainEvents`). The consumer reports here how handling it went: handled closes the parked stream message as replayed, failed opens it again, with the error, for the Janus admin to replay again or dismiss.

  ## Request Body

  **Content Types**: `application/json`

  How the replay went
  """
  @spec report_parked_stream_message_replay(
          consumer :: String.t(),
          position :: String.t(),
          body :: Janus.Client.ReportParkedStreamMessageReplayRequest.t(),
          opts :: keyword
        ) :: :ok | {:error, Janus.Client.Error.t()}
  def report_parked_stream_message_replay(consumer, position, body, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [consumer: consumer, position: position, body: body],
      call: {Janus.Client.Operations, :report_parked_stream_message_replay},
      url: "/api/domain-events/consumers/#{consumer}/parked/#{position}/replay",
      body: body,
      method: :put,
      request: [{"application/json", {Janus.Client.ReportParkedStreamMessageReplayRequest, :t}}],
      response: [
        {204, :null},
        {400, {Janus.Client.ErrorResponse, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {403, {Janus.Client.ErrorResponse, :t}},
        {404, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {409, {Janus.Client.ErrorResponse, :t}},
        {413, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Report a crash of a consumer's stream process on one stream message

  The server counts the consumer's crashes in a row at one position (a crash at another position starts the count over, and a checkpoint saved at or past it clears it). The crash that reaches the server's threshold (3 by default) parks the stream message: the server saves the consumer's checkpoint at its position, so the consumer resumes after it on its restart, and a Janus admin lists, replays or dismisses it.

  ## Request Body

  **Content Types**: `application/json`

  The position of the stream message the consumer crashed on, and the crash
  """
  @spec report_stream_crash(
          consumer :: String.t(),
          body :: Janus.Client.ReportStreamCrashRequest.t(),
          opts :: keyword
        ) :: {:ok, Janus.Client.StreamCrashResponse.t()} | {:error, Janus.Client.Error.t()}
  def report_stream_crash(consumer, body, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [consumer: consumer, body: body],
      call: {Janus.Client.Operations, :report_stream_crash},
      url: "/api/domain-events/consumers/#{consumer}/crashes",
      body: body,
      method: :post,
      request: [{"application/json", {Janus.Client.ReportStreamCrashRequest, :t}}],
      response: [
        {200, {Janus.Client.StreamCrashResponse, :t}},
        {400, {Janus.Client.ErrorResponse, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {403, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {413, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}},
        {503, {Janus.Client.ErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Reschedule a scheduled event, moving its date

  Both clients may call it: the bot for the Person its interaction resolved, the web app for the Person of its signed-in session. Only an organizer of the event may reschedule it: being Discord server admin of its Discord server makes nobody an organizer. The new date is stated as a draft's is, on the wall clock of an IANA time zone. The event stays scheduled with the new date, and every participant who was Going is Interested again, in their place on the roster, since their confirmation was for the old date. It records EventRescheduled (the new and the previous schedule, and who was Going), then RosterChanged when anyone was Going, from which the bot draws the event's post with the new date and asks everyone Interested to confirm again. The date the event already has stores and records nothing, those Going staying Going, and is answered with the event as it is, so a retried request is harmless, even once its start has passed. A start before the current instant is refused only for a date that moves the start instant or the duration, and is checked after the event: the same moment in another time zone is stored while the event is still scheduled, its start passed or not.

  ## Request Body

  **Content Types**: `application/json`

  The Person rescheduling the event, and the new date
  """
  @spec reschedule_event(
          event_id :: String.t(),
          body :: Janus.Client.RescheduleEventRequest.t(),
          opts :: keyword
        ) :: {:ok, Janus.Client.Event.t()} | {:error, Janus.Client.Error.t()}
  def reschedule_event(event_id, body, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [event_id: event_id, body: body],
      call: {Janus.Client.Operations, :reschedule_event},
      url: "/api/events/#{event_id}/reschedule",
      body: body,
      method: :post,
      request: [{"application/json", {Janus.Client.RescheduleEventRequest, :t}}],
      response: [
        {200, {Janus.Client.Event, :t}},
        {400, {Janus.Client.ErrorResponse, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {403, {Janus.Client.ErrorResponse, :t}},
        {404, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {409, {Janus.Client.RescheduleEventConflict, :t}},
        {413, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Clear a consumer's checkpoint, so that it reads the stream from the start

  Clearing a consumer that has no checkpoint is no error: the answer is the same.
  """
  @spec reset_consumer_position(consumer :: String.t(), opts :: keyword) ::
          :ok | {:error, Janus.Client.Error.t()}
  def reset_consumer_position(consumer, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [consumer: consumer],
      call: {Janus.Client.Operations, :reset_consumer_position},
      url: "/api/domain-events/consumers/#{consumer}/position",
      method: :delete,
      response: [
        {204, :null},
        {401, {Janus.Client.ErrorResponse, :t}},
        {403, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Resolve the Person behind a Discord account, creating it on first sight

  ## Request Body

  **Content Types**: `application/json`

  The member's Discord account
  """
  @spec resolve_discord_person(
          body :: Janus.Client.ResolveDiscordPersonRequest.t(),
          opts :: keyword
        ) :: {:ok, Janus.Client.DiscordPersonResponse.t()} | {:error, Janus.Client.Error.t()}
  def resolve_discord_person(body, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [body: body],
      call: {Janus.Client.Operations, :resolve_discord_person},
      url: "/api/persons/discord",
      body: body,
      method: :post,
      request: [{"application/json", {Janus.Client.ResolveDiscordPersonRequest, :t}}],
      response: [
        {200, {Janus.Client.DiscordPersonResponse, :t}},
        {201, {Janus.Client.DiscordPersonResponse, :t}},
        {400, {Janus.Client.ErrorResponse, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {403, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {413, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Ask for the next retry of an Event frozen for the consumer now

  The consumer repaired what the frozen Event's head failed on outside the stream (the bot drew an Event's forum post from its organizer's setup card), so the retry need not wait for its schedule, up to 10 minutes by default (the server's `max_retry_delay`). The server, in one transaction with the Event's frozen record locked, makes its next retry due now when its head is open and no held stream message of it is replaying, so the retry job asks for the head's replay at its next tick, through the same `event: replay` messages as any retry, marked as a retry asked for. That replay is no automatic retry: it does not count toward the retry count, and should it fail, the next retry is due after the delay the unchanged count gives, so asking again and again costs at most one replay each time and never grows the delay. Nor does it bring the Janus admin's alert forward, which comes 10 minutes by default (the server's `alert_after`) after the freeze became a critical failure, whatever the retries do. It answers 204 when that is done and when there is nothing to do: the Event is not frozen for the consumer, or a replay of it is already in flight, whose outcome sets the next retry.
  """
  @spec retry_frozen_event(consumer :: String.t(), event_id :: String.t(), opts :: keyword) ::
          :ok | {:error, Janus.Client.Error.t()}
  def retry_frozen_event(consumer, event_id, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [consumer: consumer, event_id: event_id],
      call: {Janus.Client.Operations, :retry_frozen_event},
      url: "/api/domain-events/consumers/#{consumer}/frozen-events/#{event_id}/retry",
      method: :post,
      response: [
        {204, :null},
        {401, {Janus.Client.ErrorResponse, :t}},
        {403, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Save a consumer's checkpoint, replacing the one before

  ## Request Body

  **Content Types**: `application/json`

  The position of the last message the consumer dealt with
  """
  @spec save_consumer_position(
          consumer :: String.t(),
          body :: Janus.Client.SaveConsumerPositionRequest.t(),
          opts :: keyword
        ) :: {:ok, Janus.Client.ConsumerPositionResponse.t()} | {:error, Janus.Client.Error.t()}
  def save_consumer_position(consumer, body, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [consumer: consumer, body: body],
      call: {Janus.Client.Operations, :save_consumer_position},
      url: "/api/domain-events/consumers/#{consumer}/position",
      body: body,
      method: :put,
      request: [{"application/json", {Janus.Client.SaveConsumerPositionRequest, :t}}],
      response: [
        {200, {Janus.Client.ConsumerPositionResponse, :t}},
        {400, {Janus.Client.ErrorResponse, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {403, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {413, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}},
        {503, {Janus.Client.ErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Set the date of an event gauging interest or picking a date, fixing it for good: the event is scheduled

  Both clients may call it: the bot for the Person its interaction resolved, the web app for the Person of its signed-in session. Only an organizer of the event may set its date: being Discord server admin of its Discord server makes nobody an organizer. The date is stated as a draft's is, on the wall clock of an IANA time zone, and replaces any tentative date the event had, for good: the event becomes scheduled, and its schedule is no longer tentative. Its date poll, if it is open, is closed with it, whether the date set is one of its options or not: DatePollClosed (reason set_date) is recorded, then EventScheduled, in one transaction, with no DateChosen. From EventScheduled the bot draws the event's post as scheduled and asks everyone interested to confirm. A second set date of the same event is refused as already scheduled.

  ## Request Body

  **Content Types**: `application/json`

  The Person setting the date, and the date
  """
  @spec set_date(event_id :: String.t(), body :: Janus.Client.SetDateRequest.t(), opts :: keyword) ::
          {:ok, Janus.Client.Event.t()} | {:error, Janus.Client.Error.t()}
  def set_date(event_id, body, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [event_id: event_id, body: body],
      call: {Janus.Client.Operations, :set_date},
      url: "/api/events/#{event_id}/date",
      body: body,
      method: :put,
      request: [{"application/json", {Janus.Client.SetDateRequest, :t}}],
      response: [
        {200, {Janus.Client.Event, :t}},
        {400, {Janus.Client.ErrorResponse, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {403, {Janus.Client.ErrorResponse, :t}},
        {404, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {409, {Janus.Client.SetDateConflict, :t}},
        {413, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Set the forum channel a Discord server's bot posts events in, replacing any before

  ## Request Body

  **Content Types**: `application/json`

  The forum channel, already locked by the bot
  """
  @spec set_forum_channel(
          discord_server_id :: String.t(),
          body :: Janus.Client.SetForumChannelRequest.t(),
          opts :: keyword
        ) :: {:ok, Janus.Client.ForumChannelResponse.t()} | {:error, Janus.Client.Error.t()}
  def set_forum_channel(discord_server_id, body, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [discord_server_id: discord_server_id, body: body],
      call: {Janus.Client.Operations, :set_forum_channel},
      url: "/api/discord-servers/#{discord_server_id}/forum-channel",
      body: body,
      method: :put,
      request: [{"application/json", {Janus.Client.SetForumChannelRequest, :t}}],
      response: [
        {200, {Janus.Client.ForumChannelResponse, :t}},
        {400, {Janus.Client.ErrorResponse, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {403, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {413, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Set the place of an event, change it or clear it, so that participants know where it happens

  Both clients may call it: the bot for the Person its interaction resolved, the web app for the Person of its signed-in session. Only an organizer of the event may set its place: being Discord server admin of its Discord server makes nobody an organizer. The place can be set, changed or cleared (null, or a blank string) on a draft, an event gauging interest, picking a date or scheduled. It records PlaceSet, from which the bot redraws the event's status card. The place the event already has, once trimmed, none included, is answered with the event as it is, and nothing more is recorded, so a retried request reads as the first one did.

  ## Request Body

  **Content Types**: `application/json`

  The Person setting the place, and the place
  """
  @spec set_place(
          event_id :: String.t(),
          body :: Janus.Client.SetPlaceRequest.t(),
          opts :: keyword
        ) :: {:ok, Janus.Client.Event.t()} | {:error, Janus.Client.Error.t()}
  def set_place(event_id, body, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [event_id: event_id, body: body],
      call: {Janus.Client.Operations, :set_place},
      url: "/api/events/#{event_id}/place",
      body: body,
      method: :put,
      request: [{"application/json", {Janus.Client.SetPlaceRequest, :t}}],
      response: [
        {200, {Janus.Client.Event, :t}},
        {400, {Janus.Client.ErrorResponse, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {403, {Janus.Client.ErrorResponse, :t}},
        {404, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {409, {Janus.Client.SetPlaceConflict, :t}},
        {413, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Cast the acting Person's ballot in an event's open date poll, replacing the one they cast before

  Both clients may call it: the bot for the Person its interaction resolved, whose dropdown gives yes or no per date option, the web app for the Person of its signed-in session, whose grid gives yes, if needed or no. Only a participant on the event's roster votes, and only while the poll is open. A poll holds one ballot per Person, replaced whole by each vote: the first records AvailabilitySubmitted, a different one AvailabilityChanged, and the same answers again nothing, answering the poll as it is. From either the bot redraws the tally on the status card.

  ## Request Body

  **Content Types**: `application/json`

  The Person voting, and their whole ballot
  """
  @spec vote_on_date_poll(
          event_id :: String.t(),
          body :: Janus.Client.VoteOnDatePollRequest.t(),
          opts :: keyword
        ) :: {:ok, Janus.Client.DatePoll.t()} | {:error, Janus.Client.Error.t()}
  def vote_on_date_poll(event_id, body, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [event_id: event_id, body: body],
      call: {Janus.Client.Operations, :vote_on_date_poll},
      url: "/api/events/#{event_id}/date-poll/ballot",
      body: body,
      method: :put,
      request: [{"application/json", {Janus.Client.VoteOnDatePollRequest, :t}}],
      response: [
        {200, {Janus.Client.DatePoll, :t}},
        {400, {Janus.Client.ErrorResponse, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {404, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {409, {Janus.Client.VoteOnDatePollConflict, :t}},
        {413, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Withdraw from a published event, the participant becoming Withdrawn

  Both clients may call it: the bot for the Person its interaction resolved (the Overview tab's Withdraw button), the web app for the Person of its signed-in session. A participant on the event's roster, Interested or Going, withdraws: it records ParticipantWithdrew, then RosterChanged, from which the bot tells the event's organizers and redraws its status card. The participation is kept, Withdrawn: they stay a participant, off the roster, and come back on their own by declaring interest (declareInterest) while the event accepts new attendees; confirmAttendance refuses them as not on the roster, and declineParticipation refuses them as withdrawn. A participant already Withdrawn is answered the same, and nothing more is recorded, so a repeat click reads as the first one did.

  ## Request Body

  **Content Types**: `application/json`

  The participant withdrawing
  """
  @spec withdraw_participation(
          event_id :: String.t(),
          body :: Janus.Client.WithdrawParticipationRequest.t(),
          opts :: keyword
        ) :: {:ok, Janus.Client.Participation.t()} | {:error, Janus.Client.Error.t()}
  def withdraw_participation(event_id, body, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [event_id: event_id, body: body],
      call: {Janus.Client.Operations, :withdraw_participation},
      url: "/api/events/#{event_id}/withdraw",
      body: body,
      method: :post,
      request: [{"application/json", {Janus.Client.WithdrawParticipationRequest, :t}}],
      response: [
        {200, {Janus.Client.Participation, :t}},
        {400, {Janus.Client.ErrorResponse, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {404, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {409, {Janus.Client.WithdrawParticipationConflict, :t}},
        {413, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}}
      ],
      opts: opts
    })
  end
end
