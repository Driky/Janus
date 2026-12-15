defmodule ServerWeb.DatePollController do
  @moduledoc """
  The date poll's operations. A poll is opened, read, voted on and closed
  early, and the event's date is picked from its options.
  """

  use ServerWeb, :controller
  use OpenApiSpex.ControllerSpecs

  require Logger

  alias OpenApiSpex.Schema
  alias Server.EventPlanning.Application.DatePollView
  alias ServerWeb.DatePollBody
  alias ServerWeb.EventBody
  alias ServerWeb.EventResponses
  alias ServerWeb.Schemas.CloseDatePollConflict
  alias ServerWeb.Schemas.CloseDatePollRequest
  alias ServerWeb.Schemas.DatePoll
  alias ServerWeb.Schemas.DatePollNotFound
  alias ServerWeb.Schemas.ErrorResponse
  alias ServerWeb.Schemas.Event
  alias ServerWeb.Schemas.OpenDatePollConflict
  alias ServerWeb.Schemas.OpenDatePollRequest
  alias ServerWeb.Schemas.PickDateConflict
  alias ServerWeb.Schemas.PickDateRequest
  alias ServerWeb.Schemas.ValidationErrorResponse
  alias ServerWeb.Schemas.VoteOnDatePollConflict
  alias ServerWeb.Schemas.VoteOnDatePollRequest

  plug OpenApiSpex.Plug.CastAndValidate, render_error: ServerWeb.RenderValidationErrors

  @event_id_parameter [
    in: :path,
    required: true,
    description: "The event's internal ID (EventId), a UUIDv7.",
    schema: %Schema{type: :string, format: :uuid}
  ]

  operation :show,
    operation_id: "getDatePoll",
    summary:
      "Read an event's current date poll as the acting Person may see it, or as a reader acting for no Person",
    description:
      "Both clients may call it: the bot for the Person its interaction resolved (the Dates tab, the Pick date dropdown), or for no Person from its domain event handlers, which draw the status card's tally with no actor; the web app for the Person of its signed-in session. It answers the event's current poll, the one opened last, open or closed, whatever the event's status since: a scheduled or cancelled event still answers the poll it had. Ballots are public to everyone who may see the event.",
    parameters: [
      event_id: @event_id_parameter,
      acting_person_id: [
        in: :query,
        required: false,
        description:
          "The internal ID of the Person reading the poll (PersonId, never a Discord ID), whose ballot own_ballot answers: a draft is private to its organizers. Absent for a reader acting for no Person, such as the bot's domain event handlers, who sees published events only and has no ballot.",
        schema: %Schema{type: :string, format: :uuid}
      ]
    ],
    responses: [
      ok:
        {"The event's current date poll, with the reader's own ballot", "application/json",
         DatePoll},
      not_found:
        {"No event has this ID, or it is a draft the reader may not see (reason event_not_found), or no date poll was ever opened on the event (reason no_poll)",
         "application/json", DatePollNotFound},
      unprocessable_entity:
        {"The event ID or the acting Person ID is not a UUID, or the acting Person does not exist (/acting_person_id)",
         "application/json", ValidationErrorResponse}
    ]

  def show(conn, _params) do
    params = conn.private.open_api_spex.params
    acting_person_id = Map.get(params, :acting_person_id)
    input = %{event_id: params.event_id, acting_person_id: acting_person_id}

    with :ok <- acting_reader_exists(acting_person_id),
         {:ok, view} <- Server.EventPlanning.get_date_poll(input) do
      json(conn, DatePollBody.date_poll(view))
    else
      {:error, {:invalid, [:acting_person_id], message}} ->
        ServerWeb.RenderValidationErrors.call(conn, [
          %{pointer: "/acting_person_id", message: message}
        ])

      {:error, reason} ->
        conn
        |> put_status(:not_found)
        |> json(%{errors: %{detail: no_poll_detail(reason), reason: Atom.to_string(reason)}})
    end
  end

  defp no_poll_detail(:event_not_found), do: "Not Found"
  defp no_poll_detail(:no_poll), do: "No date poll was ever opened on the event."

  # A reader acting for no Person names none.
  defp acting_reader_exists(nil), do: :ok
  defp acting_reader_exists(acting_person_id), do: acting_person_exists(acting_person_id)

  defp acting_person_exists(acting_person_id) do
    if Server.Identity.person_exists?(acting_person_id),
      do: :ok,
      else: {:error, {:invalid, [:acting_person_id], "no Person has this ID"}}
  end

  operation :open,
    operation_id: "openDatePoll",
    summary:
      "Open a date poll on an event gauging interest, or picking a date with its poll closed: the event is picking a date",
    description:
      "Both clients may call it: the bot for the Person its interaction resolved, the web app for the Person of its signed-in session. Only an organizer of the event may open a poll: being Discord server admin of its Discord server makes nobody an organizer. The poll opened is the event's current poll from then on: one closed with no date chosen is replaced, its ballots kept and counting for nothing. Opening clears the event's tentative date, the event having no schedule while it picks a date, and makes it picking a date. It records DatePollOpened, from which the bot draws the event's post with the date options, the deadline and the Vote button.",
    parameters: [event_id: @event_id_parameter],
    request_body:
      {"The Person opening the poll, and the poll as they state it", "application/json",
       OpenDatePollRequest, required: true},
    responses: [
      created: {"The poll opened, the event's current poll", "application/json", DatePoll},
      bad_request: {"The body is not valid JSON", "application/json", ErrorResponse},
      forbidden: EventResponses.not_an_organizer("open a date poll"),
      not_found: EventResponses.hidden_event(),
      conflict:
        {"No poll can be opened, and nothing is recorded: the event is a draft (reason not_published), a poll is open on it still, or was when this one was to be stored (reason poll_already_open), its date is fixed already (reason already_scheduled), it took place, is settling up or done (reason already_took_place), or it is cancelled (reason already_cancelled)",
         "application/json", OpenDatePollConflict},
      unprocessable_entity:
        {"The event ID in the path, or the body, is not what is described here, or the acting Person does not exist (/acting_person_id), or the poll breaks a rule: fewer than 2 or more than 25 date options (/options); a date option that repeats an earlier one, is before the current instant, falls on a day the calendar does not have or at a time the zone's clocks skip (/options/{index}/starts_at_local); a time zone the server does not know (/time_zone); a deadline before the current instant, not before the earliest date option, on a day the calendar does not have or at a time the zone's clocks skip (/deadline_at_local). Nothing is recorded",
         "application/json", ValidationErrorResponse},
      service_unavailable:
        {"No poll is opened, and nothing is recorded: the server could not make the poll the event's current one, the one with the last ID, its clock being behind the one that made the last poll's ID. The same request succeeds once that clock has caught up, so the client may send it again",
         "application/json", ErrorResponse}
    ]

  def open(%{body_params: request} = conn, _params) do
    %{event_id: event_id} = conn.private.open_api_spex.params

    input = %{
      event_id: event_id,
      acting_person_id: request.acting_person_id,
      poll: Map.delete(request, :acting_person_id)
    }

    with :ok <- acting_person_exists(request.acting_person_id),
         {:ok, poll} <- Server.EventPlanning.open_date_poll(input) do
      # A poll just opened holds no ballot, so neither the roster nor the
      # reader changes what it answers.
      conn
      |> put_status(:created)
      |> json(DatePollBody.date_poll(DatePollView.of(poll, [], nil)))
    else
      {:error, {:invalid, field_path, message}} ->
        pointer = "/" <> Enum.join(field_path, "/")
        ServerWeb.RenderValidationErrors.call(conn, [%{pointer: pointer, message: message}])

      {:error, :overtaken} ->
        overtaken(conn, event_id)

      {:error, reason} ->
        not_opened(conn, reason)
    end
  end

  # The client hears what to do; the log adds what to look at, since only
  # clocks far apart keep it going.
  defp overtaken(conn, event_id) do
    Logger.warning(
      "Could not open a date poll on event #{event_id}: every ID made for it comes before its " <>
        "last poll's, so this server's clock is behind the one that made that ID. Openings on " <>
        "this event fail until it has caught up."
    )

    conn
    |> put_status(:service_unavailable)
    |> json(%{
      errors: %{
        detail:
          "The server could not make the poll the event's current one: its clock is behind the " <>
            "one that made the last poll's ID. Nothing is recorded: try again in a moment."
      }
    })
  end

  defp not_opened(conn, :not_found) do
    conn
    |> put_status(:not_found)
    |> json(ServerWeb.ErrorJSON.render("404.json", %{}))
  end

  defp not_opened(conn, :not_an_organizer) do
    conn
    |> put_status(:forbidden)
    |> json(%{errors: %{detail: "Only the event's organizers may open a date poll."}})
  end

  defp not_opened(conn, reason)
       when reason in [
              :not_published,
              :poll_already_open,
              :already_scheduled,
              :already_took_place,
              :already_cancelled
            ] do
    conn
    |> put_status(:conflict)
    |> json(%{errors: %{detail: open_conflict_detail(reason), reason: Atom.to_string(reason)}})
  end

  defp open_conflict_detail(:not_published),
    do: "The event is a draft: a date poll is opened once it is published."

  defp open_conflict_detail(:poll_already_open),
    do: "The event's date poll is still open: close it before opening another."

  defp open_conflict_detail(:already_scheduled),
    do: "The event is scheduled already: its date is fixed."

  defp open_conflict_detail(:already_took_place),
    do: "The event already took place: no date poll can be opened on it."

  defp open_conflict_detail(:already_cancelled),
    do: "The event is cancelled: no date poll can be opened on it."

  operation :vote,
    operation_id: "voteOnDatePoll",
    summary:
      "Cast the acting Person's ballot in an event's open date poll, replacing the one they cast before",
    description:
      "Both clients may call it: the bot for the Person its interaction resolved, whose dropdown gives yes or no per date option, the web app for the Person of its signed-in session, whose grid gives yes, if needed or no. Only a participant on the event's roster votes, and only while the poll is open. A poll holds one ballot per Person, replaced whole by each vote: the first records AvailabilitySubmitted, a different one AvailabilityChanged, and the same answers again nothing, answering the poll as it is. From either the bot redraws the tally on the status card.",
    parameters: [event_id: @event_id_parameter],
    request_body:
      {"The Person voting, and their whole ballot", "application/json", VoteOnDatePollRequest,
       required: true},
    responses: [
      ok:
        {"The poll with the ballot cast, as getDatePoll answers it to the acting Person",
         "application/json", DatePoll},
      bad_request: {"The body is not valid JSON", "application/json", ErrorResponse},
      not_found: EventResponses.hidden_event(),
      conflict:
        {"The vote is not taken, and nothing is recorded, for the first of these that holds: the event is a draft (reason not_published); it took place, is settling up, done or cancelled (reason no_longer_open); no date poll was ever opened on it, such as one gauging interest (reason no_poll); its current poll is closed (reason poll_closed); the acting Person is not on its roster (reason not_on_roster)",
         "application/json", VoteOnDatePollConflict},
      unprocessable_entity:
        {"The event ID in the path, or the body, is not what is described here, or the acting Person does not exist (/acting_person_id), or the ballot is not one answer for every date option of the current poll, each exactly once: a date option that is not the poll's, or one answered twice (/answers/{index}/option_id), or a date option of the poll left out (/answers). The ballot is checked against the poll last, once every conflict is ruled out. Nothing is recorded",
         "application/json", ValidationErrorResponse}
    ]

  def vote(%{body_params: request} = conn, _params) do
    %{event_id: event_id} = conn.private.open_api_spex.params

    input = %{
      event_id: event_id,
      acting_person_id: request.acting_person_id,
      answers:
        for answer <- request.answers do
          %{option_id: answer.option_id, answer: answer(answer.answer)}
        end
    }

    with :ok <- acting_person_exists(request.acting_person_id),
         {:ok, view} <- Server.EventPlanning.vote_on_date_poll(input) do
      json(conn, DatePollBody.date_poll(view))
    else
      {:error, {:invalid, field_path, message}} ->
        pointer = "/" <> Enum.join(field_path, "/")
        ServerWeb.RenderValidationErrors.call(conn, [%{pointer: pointer, message: message}])

      {:error, :not_found} ->
        conn
        |> put_status(:not_found)
        |> json(ServerWeb.ErrorJSON.render("404.json", %{}))

      {:error, reason} ->
        conn
        |> put_status(:conflict)
        |> json(%{
          errors: %{detail: vote_conflict_detail(reason), reason: Atom.to_string(reason)}
        })
    end
  end

  # The spec's enum, so the cast let through nothing else.
  defp answer("yes"), do: :yes
  defp answer("if_needed"), do: :if_needed
  defp answer("no"), do: :no

  defp vote_conflict_detail(:not_published),
    do: "The event is a draft: its date poll takes votes once it is published."

  defp vote_conflict_detail(:no_longer_open),
    do: "The event took place, is settling up, done or cancelled: its date poll takes no vote."

  defp vote_conflict_detail(:no_poll), do: "No date poll was ever opened on the event."

  defp vote_conflict_detail(:poll_closed),
    do: "The event's date poll is closed: it takes no vote."

  defp vote_conflict_detail(:not_on_roster),
    do:
      "Only a participant on the event's roster votes: declare interest first (declareInterest)."

  operation :close,
    operation_id: "closeDatePoll",
    summary: "Close an event's open date poll early, once and for good, without picking a date",
    description:
      "Both clients may call it: the bot for the Person its interaction resolved, the web app for the Person of its signed-in session. The request names the poll the Person saw (date_poll_id): once another one replaced it, the close is refused (poll_changed), since a poll closes for good. Only an organizer of the event may close its poll: being Discord server admin of its Discord server makes nobody an organizer. The poll is closed for good and takes no vote afterwards; the event stays picking a date and waits for its organizers, who pick one of the poll's date options (pickDate), set any date (setDate) or open a new poll (openDatePoll). It records DatePollClosed with the reason organizer, from which the bot redraws the status card with the final tally and no Vote button; the organizers get no poll-closed notice, since one of them closed it. A poll closed already, by anything, records nothing and is answered as it is, so a second click is harmless. So is the poll of an event no longer picking a date, which the pick, the set date or the cancel closed. A close that another write overtakes is decided again on the poll stored then.",
    parameters: [event_id: @event_id_parameter],
    request_body:
      {"The Person closing the poll, and the poll", "application/json", CloseDatePollRequest,
       required: true},
    responses: [
      ok:
        {"The event's current poll, as getDatePoll answers it to the acting Person: closed, except where the description says it may be open",
         "application/json", DatePoll},
      bad_request: {"The body is not valid JSON", "application/json", ErrorResponse},
      forbidden: EventResponses.not_an_organizer("close its date poll"),
      not_found: EventResponses.hidden_event(),
      conflict:
        {"No poll is closed, and nothing is recorded: the event is a draft (reason not_published), no date poll was ever opened on it (reason no_poll), or the poll named is not its current one (reason poll_changed)",
         "application/json", CloseDatePollConflict},
      unprocessable_entity:
        {"The event ID in the path, or the body, is not what is described here, or the acting Person does not exist (/acting_person_id). A date option (option_id) is a field described nowhere here, refused like any other: closing picks no date. Nothing is recorded",
         "application/json", ValidationErrorResponse}
    ]

  def close(%{body_params: request} = conn, _params) do
    %{event_id: event_id} = conn.private.open_api_spex.params

    input = %{
      event_id: event_id,
      date_poll_id: request.date_poll_id,
      acting_person_id: request.acting_person_id
    }

    with :ok <- acting_person_exists(request.acting_person_id),
         {:ok, view} <- Server.EventPlanning.close_date_poll(input) do
      json(conn, DatePollBody.date_poll(view))
    else
      {:error, {:invalid, [:acting_person_id], message}} ->
        ServerWeb.RenderValidationErrors.call(conn, [
          %{pointer: "/acting_person_id", message: message}
        ])

      {:error, reason} ->
        not_closed(conn, reason)
    end
  end

  defp not_closed(conn, :not_found) do
    conn
    |> put_status(:not_found)
    |> json(ServerWeb.ErrorJSON.render("404.json", %{}))
  end

  defp not_closed(conn, :not_an_organizer) do
    conn
    |> put_status(:forbidden)
    |> json(%{errors: %{detail: "Only the event's organizers may close its date poll."}})
  end

  defp not_closed(conn, reason) when reason in [:not_published, :no_poll, :poll_changed] do
    conn
    |> put_status(:conflict)
    |> json(%{errors: %{detail: close_conflict_detail(reason), reason: Atom.to_string(reason)}})
  end

  defp close_conflict_detail(:not_published),
    do: "The event is a draft: it has no date poll to close."

  defp close_conflict_detail(:no_poll), do: "No date poll was ever opened on the event."

  defp close_conflict_detail(:poll_changed),
    do: "The date poll to close is not the event's current one."

  operation :pick,
    operation_id: "pickDate",
    summary:
      "Pick one date option of an event's current date poll as its date, fixing it for good: the event is scheduled",
    description:
      "Both clients may call it: the bot for the Person its interaction resolved, the web app for the Person of its signed-in session. Only an organizer of the event may pick its date: being Discord server admin of its Discord server makes nobody an organizer. Any date option of the current poll may be picked, whatever the tally says and whether or not anyone voted, while the poll is open, which closes it, or once it is closed. The event becomes scheduled with the date option's start and the poll's duration and time zone. It records DatePollClosed with the reason pick when the poll was open, then DateChosen, then EventScheduled, from which the bot draws the event's post as scheduled and asks everyone interested to confirm, as after a set date. A second pick of the same event is refused as already scheduled.",
    parameters: [event_id: @event_id_parameter],
    request_body:
      {"The Person picking the date, and the date option they pick", "application/json",
       PickDateRequest, required: true},
    responses: [
      ok: {"The event, scheduled with the date option picked", "application/json", Event},
      bad_request: {"The body is not valid JSON", "application/json", ErrorResponse},
      forbidden: EventResponses.not_an_organizer("pick its date"),
      not_found: EventResponses.hidden_event(),
      conflict:
        {"No date is picked, and nothing is recorded: the event is a draft (reason not_published), it is gauging interest with no poll ever opened (reason no_poll), its date is fixed already (reason already_scheduled), it took place, is settling up or done (reason already_took_place), it is cancelled (reason already_cancelled), or the start of the date option picked has passed (reason option_passed)",
         "application/json", PickDateConflict},
      unprocessable_entity:
        {"The event ID in the path, or the body, is not what is described here, or the acting Person does not exist (/acting_person_id), or the date option is not one of the event's current poll's (/option_id). A date stated freely (schedule) is a field described nowhere here, refused like any other: any date is set with setDate. Nothing is recorded",
         "application/json", ValidationErrorResponse}
    ]

  def pick(%{body_params: request} = conn, _params) do
    %{event_id: event_id} = conn.private.open_api_spex.params

    input = %{
      event_id: event_id,
      acting_person_id: request.acting_person_id,
      option_id: request.option_id
    }

    with :ok <- acting_person_exists(request.acting_person_id),
         {:ok, event} <- Server.EventPlanning.pick_date(input) do
      json(conn, EventBody.event(event))
    else
      {:error, {:invalid, [field], message}} ->
        ServerWeb.RenderValidationErrors.call(conn, [%{pointer: "/#{field}", message: message}])

      {:error, reason} ->
        not_picked(conn, reason)
    end
  end

  defp not_picked(conn, :not_found) do
    conn
    |> put_status(:not_found)
    |> json(ServerWeb.ErrorJSON.render("404.json", %{}))
  end

  defp not_picked(conn, :not_an_organizer) do
    conn
    |> put_status(:forbidden)
    |> json(%{errors: %{detail: "Only the event's organizers may pick its date."}})
  end

  defp not_picked(conn, reason)
       when reason in [
              :not_published,
              :no_poll,
              :already_scheduled,
              :already_took_place,
              :already_cancelled,
              :option_passed
            ] do
    conn
    |> put_status(:conflict)
    |> json(%{errors: %{detail: pick_conflict_detail(reason), reason: Atom.to_string(reason)}})
  end

  defp pick_conflict_detail(:not_published),
    do: "The event is a draft: it has no date poll to pick from."

  defp pick_conflict_detail(:no_poll),
    do: "No date poll was ever opened on the event: its date is set directly."

  defp pick_conflict_detail(:already_scheduled),
    do: "The event is scheduled already: its date is fixed."

  defp pick_conflict_detail(:already_took_place),
    do: "The event already took place: its date can no longer be picked."

  defp pick_conflict_detail(:already_cancelled),
    do: "The event is cancelled: its date can no longer be picked."

  defp pick_conflict_detail(:option_passed),
    do: "The start of the date option picked has passed."
end
