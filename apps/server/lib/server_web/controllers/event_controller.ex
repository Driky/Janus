defmodule ServerWeb.EventController do
  use ServerWeb, :controller
  use OpenApiSpex.ControllerSpecs

  require Logger

  alias OpenApiSpex.Header
  alias OpenApiSpex.Schema
  alias ServerWeb.EventBody
  alias ServerWeb.Schemas.CancelEventConflict
  alias ServerWeb.Schemas.CancelEventRequest
  alias ServerWeb.Schemas.ConfirmAttendanceConflict
  alias ServerWeb.Schemas.ConfirmAttendanceRequest
  alias ServerWeb.Schemas.DeclareInterestConflict
  alias ServerWeb.Schemas.DeclareInterestRequest
  alias ServerWeb.Schemas.DeclineParticipationConflict
  alias ServerWeb.Schemas.DeclineParticipationRequest
  alias ServerWeb.Schemas.DraftEventConflict
  alias ServerWeb.Schemas.DraftEventRequest
  alias ServerWeb.Schemas.ErrorResponse
  alias ServerWeb.Schemas.Event
  alias ServerWeb.Schemas.Participation
  alias ServerWeb.Schemas.PublishEventConflict
  alias ServerWeb.Schemas.PublishEventRequest
  alias ServerWeb.Schemas.RecordEventForumPostRequest
  alias ServerWeb.Schemas.RescheduleEventConflict
  alias ServerWeb.Schemas.RescheduleEventRequest
  alias ServerWeb.Schemas.SetDateConflict
  alias ServerWeb.Schemas.SetDateRequest
  alias ServerWeb.Schemas.SetPlaceConflict
  alias ServerWeb.Schemas.SetPlaceRequest
  alias ServerWeb.Schemas.ValidationErrorResponse
  alias ServerWeb.Schemas.WithdrawParticipationConflict
  alias ServerWeb.Schemas.WithdrawParticipationRequest

  # Before the cast, so a client other than the bot gets 403 for any
  # Discord server it states, whatever the spec would make of it. Every
  # action runs it but publishing, declaring interest, confirming
  # attendance, declining, withdrawing and cancelling, which take no Discord
  # server and refuse one in the cast, from any client, as a field the spec
  # does not describe. An action added later runs it unless it is listed
  # here.
  plug ServerWeb.RequireBotForDiscordServer
       when action not in [
              :publish,
              :declare_interest,
              :confirm_attendance,
              :decline_participation,
              :withdraw_participation,
              :cancel,
              :set_place,
              :set_date,
              :reschedule
            ]

  # Before the cast too: only the bot creates forum posts, so any other
  # client gets 403 whatever it sends.
  plug :require_bot when action in [:record_forum_post]
  plug OpenApiSpex.Plug.CastAndValidate, render_error: ServerWeb.RenderValidationErrors

  @event_id_parameter [
    in: :path,
    required: true,
    description: "The event's internal ID (EventId), a UUIDv7.",
    schema: %Schema{type: :string, format: :uuid}
  ]

  operation :draft,
    operation_id: "draftEvent",
    summary:
      "Draft an event, with a fixed date or as a call for interest, private to its organizers until it is published",
    description:
      "Only the bot may call it: an event belongs to the Discord server whose forum it is posted in, so the request states that Discord server (server), which only the bot may state. The mode states how the event starts: a fixed date, which needs its schedule and publishing makes scheduled, or a call for interest, with a tentative date or none (a null schedule), which publishing makes gauge interest. A request that states no mode is in the mode its schedule states. A request drafted again from a draft names it (drafted_again_from), and the new draft gets the place that draft holds.",
    request_body:
      {"The event to draft, and the Person drafting it", "application/json", DraftEventRequest,
       required: true},
    responses: [
      created:
        {"The event is drafted, private to its organizers, with its first organizer the acting Person",
         "application/json", Event,
         headers: %{
           "Location" => %Header{
             description: "The drafted event's URL, /api/events/{event_id}.",
             schema: %Schema{type: :string}
           }
         }},
      bad_request: {"The body is not valid JSON", "application/json", ErrorResponse},
      forbidden:
        {"The client is not the bot, which alone may state a Discord server (server): nothing is recorded",
         "application/json", ErrorResponse},
      conflict:
        {"The Discord server has no forum channel yet, which a Discord server admin sets with /setup (reason no_forum_channel): an event drafted there could never be published, so nothing is recorded. Checked once the Discord server ID is valid, before the other fields. A retry of a request that drafted its event still gets it",
         "application/json", DraftEventConflict},
      unprocessable_entity:
        {"The body is not the request described here, or the domain refuses it, naming the field: an acting Person who does not exist (/acting_person_id), a title that is only whitespace (/title), a fixed date with a null schedule (/schedule), a start, fixed or tentative, the calendar or the zone's clocks do not have or one before the current instant (/schedule/starts_at_local), a time zone the server's database does not know (/schedule/time_zone), an idempotency key the acting Person already used for another request (/idempotency_key), or an ID to draft again from that is not an event the acting Person organizes, a UUID that is not an EventId (version 7) included (/drafted_again_from, one message for every such ID). Nothing is recorded",
         "application/json", ValidationErrorResponse}
    ]

  # CastAndValidate leaves the body, cast by the spec, in body_params with
  # atom keys. The web layer checks with the Identity context that the
  # acting Person exists, then Event Planning drafts: neither context calls
  # the other.
  def draft(%{body_params: request} = conn, _params) do
    with :ok <- acting_person_exists(request.acting_person_id),
         {:ok, event, outcome} <-
           Server.EventPlanning.draft_event(
             draft_input(request),
             ServerWeb.ForumChannelOfDiscordServer
           ) do
      remember_time_zone(request.acting_person_id, event, outcome)

      conn
      |> put_status(:created)
      |> put_resp_header("location", "/api/events/#{event.id.value}")
      |> json(EventBody.event(event))
    else
      {:error, {:invalid, field_path, message}} ->
        pointer = "/" <> Enum.join(field_path, "/")
        ServerWeb.RenderValidationErrors.call(conn, [%{pointer: pointer, message: message}])

      {:error, :no_forum_channel} ->
        conn
        |> put_status(:conflict)
        |> json(%{
          errors: %{
            detail:
              "The Discord server has no forum channel yet: a Discord server admin must run /setup there first.",
            reason: "no_forum_channel"
          }
        })
    end
  end

  # The draft's zone becomes its organizer's, to prefill their next form.
  # It is only a prefill, so a failure is logged and never fails the draft,
  # which has committed. A retried draft remembers its zone only when the
  # organizer remembers none: a late retry of an older draft would put back
  # the zone a newer one remembered, while the first request may have
  # committed and died before remembering. A draft with no schedule, a
  # call for interest with no date, has no zone, and leaves the
  # organizer's as it is; a tentative date's zone is remembered as a fixed
  # date's is. Identity remembers it,
  # through its public API: Event Planning never reaches into another
  # context.
  defp remember_time_zone(_acting_person_id, %{schedule: nil}, _outcome), do: :ok

  defp remember_time_zone(acting_person_id, event, outcome) do
    time_zone = event.schedule.time_zone.name
    when_remembered = if outcome == :drafted, do: :replace, else: :keep

    case Server.Identity.remember_time_zone(acting_person_id, time_zone, when_remembered) do
      :ok -> :ok
      {:error, reason} -> log_time_zone_not_remembered(acting_person_id, inspect(reason))
    end
  rescue
    exception -> log_time_zone_not_remembered(acting_person_id, Exception.message(exception))
  end

  defp log_time_zone_not_remembered(acting_person_id, why) do
    Logger.warning(
      "Could not remember the time zone of Person #{acting_person_id} after their draft: #{why}"
    )
  end

  # The body is read by field, not matched: Plug types body_params with
  # string keys, so Dialyzer refuses a pattern with an atom key.
  defp draft_input(request) do
    %{
      acting_person_id: request.acting_person_id,
      idempotency_key: request.idempotency_key,
      discord_server_id: request.server.discord_server_id,
      title: request.title,
      description: request.description,
      mode: Map.get(request, :mode),
      schedule: schedule_input(request.schedule),
      drafted_again_from: Map.get(request, :drafted_again_from)
    }
  end

  # A call for interest with no date yet states a null schedule.
  defp schedule_input(nil), do: nil

  defp schedule_input(schedule) do
    %{
      starts_at_local: schedule.starts_at_local,
      time_zone: schedule.time_zone,
      duration_minutes: schedule.duration_minutes
    }
  end

  # A reader acting for no Person names none.
  defp acting_reader_exists(nil), do: :ok
  defp acting_reader_exists(acting_person_id), do: acting_person_exists(acting_person_id)

  defp acting_person_exists(acting_person_id) do
    if Server.Identity.person_exists?(acting_person_id),
      do: :ok,
      else: {:error, {:invalid, [:acting_person_id], "no Person has this ID"}}
  end

  operation :show,
    operation_id: "getEvent",
    summary: "Read an event as the acting Person may see it, or as a reader acting for no Person",
    description:
      "Both clients may call it: the bot for the Person its interaction resolved, or for no Person from its domain event handlers, which render current state with no actor; the web app for the Person of its signed-in session. A reader acting for no Person sees published events only.",
    parameters: [
      event_id: @event_id_parameter,
      acting_person_id: [
        in: :query,
        required: false,
        description:
          "The internal ID of the Person reading the event (PersonId, never a Discord ID): a draft is private to its organizers. Absent for a reader acting for no Person, such as the bot's domain event handlers, who sees published events only.",
        schema: %Schema{type: :string, format: :uuid}
      ]
    ],
    responses: [
      ok: {"The event, as the acting Person may see it", "application/json", Event},
      not_found:
        {"No event has this ID, or it is a draft, cancelled or not, the reader may not see: a draft is private to its organizers until it is published, and stays so when it is cancelled first, so a reader acting for no Person sees none",
         "application/json", ErrorResponse},
      unprocessable_entity:
        {"The event ID or the acting Person ID is not a UUID, or the acting Person does not exist",
         "application/json", ValidationErrorResponse}
    ]

  # CastAndValidate leaves the parameters, cast by the spec, in
  # conn.private.open_api_spex.params under atom keys; the query's acting
  # Person is absent for a reader acting for no Person.
  def show(conn, _params) do
    params = conn.private.open_api_spex.params
    acting_person_id = Map.get(params, :acting_person_id)

    with :ok <- acting_reader_exists(acting_person_id),
         {:ok, event} <-
           Server.EventPlanning.get_event(%{
             event_id: params.event_id,
             acting_person_id: acting_person_id
           }) do
      json(conn, EventBody.event(event))
    else
      {:error, :not_found} ->
        conn
        |> put_status(:not_found)
        |> json(ServerWeb.ErrorJSON.render("404.json", %{}))

      {:error, {:invalid, [:acting_person_id], message}} ->
        ServerWeb.RenderValidationErrors.call(conn, [
          %{pointer: "/acting_person_id", message: message}
        ])
    end
  end

  operation :publish,
    operation_id: "publishEvent",
    summary: "Publish a draft event, so that the bot posts it in the Discord server's forum",
    description:
      "Both clients may call it: the bot for the Person its interaction resolved, the web app for the Person of its signed-in session. Only an organizer of the event may publish it: being Discord server admin of its Discord server makes nobody an organizer. Publishing fixes the forum channel the Discord server has now as the event's (forum_post), for good, and records EventPublished, from which the bot creates the forum post. A draft whose start has passed is refused, as drafting refuses such a start; a draft with no start is not.",
    parameters: [event_id: @event_id_parameter],
    request_body:
      {"The Person publishing the event", "application/json", PublishEventRequest, required: true},
    responses: [
      ok:
        {"The event is published, as it is once published: an event drafted with a fixed start is scheduled, one with none gauges interest; its forum_post names the forum channel, with no post yet",
         "application/json", Event},
      bad_request: {"The body is not valid JSON", "application/json", ErrorResponse},
      not_found:
        {"No event has this ID, or it is a draft, cancelled or not, the acting Person may not see: a draft is private to its organizers until it is published, and being Discord server admin of its Discord server makes nobody an organizer",
         "application/json", ErrorResponse},
      conflict:
        {"The event cannot be published, and nothing is recorded: it is not a draft (already published, or cancelled; reason not_a_draft), its start has passed (reason start_passed), or its Discord server has no forum channel yet, which a Discord server admin sets with /setup (reason no_forum_channel). The reasons are checked in that order",
         "application/json", PublishEventConflict},
      unprocessable_entity:
        {"The event ID in the path, or the body, is not what is described here, or the acting Person does not exist (/acting_person_id). A Discord server (server) is a field described nowhere here, refused like any other",
         "application/json", ValidationErrorResponse}
    ]

  # The web layer checks with Identity that the acting Person exists, then
  # Event Planning publishes for that Person, reading the Discord server's
  # forum channel from Discord Integration through the adapter it is
  # handed: neither context calls the other.
  def publish(%{body_params: request} = conn, _params) do
    %{event_id: event_id} = conn.private.open_api_spex.params
    input = %{event_id: event_id, acting_person_id: request.acting_person_id}

    with :ok <- acting_person_exists(request.acting_person_id),
         {:ok, event} <-
           Server.EventPlanning.publish_event(input, ServerWeb.ForumChannelOfDiscordServer) do
      json(conn, EventBody.event(event))
    else
      {:error, {:invalid, field_path, message}} ->
        pointer = "/" <> Enum.join(field_path, "/")
        ServerWeb.RenderValidationErrors.call(conn, [%{pointer: pointer, message: message}])

      {:error, reason} ->
        not_published(conn, reason)
    end
  end

  defp not_published(conn, :not_found) do
    conn
    |> put_status(:not_found)
    |> json(ServerWeb.ErrorJSON.render("404.json", %{}))
  end

  defp not_published(conn, :not_a_draft) do
    conn
    |> put_status(:conflict)
    |> json(%{
      errors: %{
        detail: "The event is not a draft: it is already published, or cancelled.",
        reason: "not_a_draft"
      }
    })
  end

  defp not_published(conn, :start_passed) do
    conn
    |> put_status(:conflict)
    |> json(%{
      errors: %{
        detail: "The event's start has passed: it can no longer be published.",
        reason: "start_passed"
      }
    })
  end

  defp not_published(conn, :no_forum_channel) do
    conn
    |> put_status(:conflict)
    |> json(%{
      errors: %{
        detail:
          "The event's Discord server has no forum channel yet: a Discord server admin must run /setup there first.",
        reason: "no_forum_channel"
      }
    })
  end

  operation :declare_interest,
    operation_id: "declareInterest",
    summary: "Declare interest in a published event, joining its roster as Interested",
    description:
      "Both clients may call it: the bot for the Person its interaction resolved (the status card's Interested button), the web app for the Person of its signed-in session. It records InterestDeclared, then RosterChanged, from which the bot redraws the event's status card with the new counts. A participant Going is Interested again, since Interested is an RSVP answer too, and a participant Declined comes back to the roster Interested, as anyone joins; both record the same. A Person already Interested is answered the same, and nothing more is recorded, so a repeat click reads as the first one did.",
    parameters: [event_id: @event_id_parameter],
    request_body:
      {"The Person declaring interest", "application/json", DeclareInterestRequest,
       required: true},
    responses: [
      ok:
        {"The Person is Interested, on the event's roster: newly, again after being Going or Declined, or as they were already",
         "application/json", Participation},
      bad_request: {"The body is not valid JSON", "application/json", ErrorResponse},
      not_found:
        {"No event has this ID, or it is a draft the acting Person may not see: a draft is private to its organizers until it is published. Nothing is recorded",
         "application/json", ErrorResponse},
      conflict:
        {"The event takes no interest, and nothing is recorded: it is a draft its organizer sees (reason not_published), or it took place, is settling up, done or cancelled (reason no_longer_open)",
         "application/json", DeclareInterestConflict},
      unprocessable_entity:
        {"The event ID in the path, or the body, is not what is described here, or the acting Person does not exist (/acting_person_id). A Discord server (server) is a field described nowhere here, refused like any other. Nothing is recorded",
         "application/json", ValidationErrorResponse}
    ]

  # The web layer checks with Identity that the acting Person exists, then
  # Event Planning declares the interest of that Person.
  def declare_interest(%{body_params: request} = conn, _params) do
    %{event_id: event_id} = conn.private.open_api_spex.params

    input = %{event_id: event_id, acting_person_id: request.acting_person_id}

    with :ok <- acting_person_exists(request.acting_person_id),
         {:ok, participation} <- Server.EventPlanning.declare_interest(input) do
      json(conn, %{
        event_id: participation.event_id.value,
        person_id: participation.person_id.value,
        status: Atom.to_string(participation.status)
      })
    else
      {:error, {:invalid, field_path, message}} ->
        pointer = "/" <> Enum.join(field_path, "/")
        ServerWeb.RenderValidationErrors.call(conn, [%{pointer: pointer, message: message}])

      {:error, reason} ->
        no_interest_declared(conn, reason)
    end
  end

  defp no_interest_declared(conn, :not_found) do
    conn
    |> put_status(:not_found)
    |> json(ServerWeb.ErrorJSON.render("404.json", %{}))
  end

  defp no_interest_declared(conn, :not_published) do
    conn
    |> put_status(:conflict)
    |> json(%{
      errors: %{
        detail: "The event is not published: it takes no interest while it is a draft.",
        reason: "not_published"
      }
    })
  end

  defp no_interest_declared(conn, :no_longer_open) do
    conn
    |> put_status(:conflict)
    |> json(%{
      errors: %{
        detail:
          "The event no longer takes interest: it took place, is settling up, done or cancelled.",
        reason: "no_longer_open"
      }
    })
  end

  operation :confirm_attendance,
    operation_id: "confirmAttendance",
    summary:
      "Confirm attendance at a scheduled event, a participant on its roster becoming Going",
    description:
      "Both clients may call it: the bot for the Person its interaction resolved (the status card's Going button), the web app for the Person of its signed-in session. Only a participant on the event's roster confirms: anyone joins it as Interested first, a participant who declined included. It records AttendanceConfirmed, then RosterChanged, from which the bot redraws the event's status card with the new counts. A participant already Going is answered the same, and nothing more is recorded, so a repeat click reads as the first one did, whatever its expected_schedule_event_version: a reschedule turns everyone Going back to Interested, so one Going now confirmed the current date. No event holds the settings for accepting new attendees or a maximum headcount yet, so neither refuses Going.",
    parameters: [event_id: @event_id_parameter],
    request_body:
      {"The participant confirming attendance", "application/json", ConfirmAttendanceRequest,
       required: true},
    responses: [
      ok:
        {"The participant is Going, an attendee of the event: newly, or as they were already",
         "application/json", Participation},
      bad_request: {"The body is not valid JSON", "application/json", ErrorResponse},
      not_found:
        {"No event has this ID, or it is a draft the acting Person may not see: a draft is private to its organizers until it is published. Nothing is recorded",
         "application/json", ErrorResponse},
      conflict:
        {"The Person cannot be Going, and nothing is recorded: the event is a draft its organizer sees (reason not_published); it took place, is settling up, done or cancelled (reason no_longer_open); it gauges interest or picks a date, not scheduled yet (reason not_scheduled); the Going was drawn for a date the event no longer has, its expected_schedule_event_version not the event's schedule_event_version, or left out once a date set or a reschedule changed the date publishing set (reason date_changed); or the Person is not on its roster, having no participation in it, never having declared interest, or being Declined (reason not_on_roster). The reasons are checked in that order",
         "application/json", ConfirmAttendanceConflict},
      unprocessable_entity:
        {"The event ID in the path, or the body, is not what is described here, or the acting Person does not exist (/acting_person_id). A Discord server (server) is a field described nowhere here, refused like any other. Nothing is recorded",
         "application/json", ValidationErrorResponse}
    ]

  # The web layer checks with Identity that the acting Person exists, then
  # Event Planning confirms the attendance of that Person.
  def confirm_attendance(%{body_params: request} = conn, _params) do
    %{event_id: event_id} = conn.private.open_api_spex.params

    input = %{
      event_id: event_id,
      acting_person_id: request.acting_person_id,
      expected_schedule_event_version: Map.get(request, :expected_schedule_event_version)
    }

    with :ok <- acting_person_exists(request.acting_person_id),
         {:ok, participation} <- Server.EventPlanning.confirm_attendance(input) do
      json(conn, %{
        event_id: participation.event_id.value,
        person_id: participation.person_id.value,
        status: Atom.to_string(participation.status)
      })
    else
      {:error, {:invalid, field_path, message}} ->
        pointer = "/" <> Enum.join(field_path, "/")
        ServerWeb.RenderValidationErrors.call(conn, [%{pointer: pointer, message: message}])

      {:error, reason} ->
        not_going(conn, reason)
    end
  end

  defp not_going(conn, :not_found) do
    conn
    |> put_status(:not_found)
    |> json(ServerWeb.ErrorJSON.render("404.json", %{}))
  end

  defp not_going(conn, reason) do
    conn
    |> put_status(:conflict)
    |> json(%{errors: %{detail: not_going_detail(reason), reason: Atom.to_string(reason)}})
  end

  defp not_going_detail(:not_published),
    do: "The event is not published: it takes no Going while it is a draft."

  defp not_going_detail(:no_longer_open),
    do: "The event no longer takes Going: it took place, is settling up, done or cancelled."

  defp not_going_detail(:not_scheduled),
    do: "The event is not scheduled yet: it takes Going once its date is fixed."

  defp not_going_detail(:date_changed), do: date_changed_detail()

  defp not_going_detail(:not_on_roster),
    do: "The Person is not on the event's roster: they must declare interest first."

  defp date_changed_detail,
    do:
      "The event's date changed since the button was drawn: the Person never saw the date they would answer for."

  operation :decline_participation,
    operation_id: "declineParticipation",
    summary: "Decline a published event, Can't make it, the Person becoming Declined",
    description:
      "Both clients may call it: the bot for the Person its interaction resolved (the status card's Can't make it button), the web app for the Person of its signed-in session. Anyone who may see the event may decline, whether or not they have a participation in it. It records ParticipationDeclined, then, for a participant who was on the roster (Interested or Going), RosterChanged; a Person with no participation never was on the roster, and only ParticipationDeclined is recorded. The bot redraws the event's status card with the new counts from either. A Person already Declined is answered the same, and nothing more is recorded, so a repeat click reads as the first one did, whatever its expected_schedule_event_version. A Declined participant comes back by declaring interest (declareInterest), as anyone joins; confirmAttendance refuses them as not on the roster. A participant who withdrew (withdrawParticipation) cannot decline: Declined would let them skip the rule that they come back on their own only while the event accepts new attendees, and would lose that they withdrew.",
    parameters: [event_id: @event_id_parameter],
    request_body:
      {"The Person declining", "application/json", DeclineParticipationRequest, required: true},
    responses: [
      ok:
        {"The Person is Declined, off the event's roster: newly, or as they were already",
         "application/json", Participation},
      bad_request: {"The body is not valid JSON", "application/json", ErrorResponse},
      not_found:
        {"No event has this ID, or it is a draft the acting Person may not see: a draft is private to its organizers until it is published. Nothing is recorded",
         "application/json", ErrorResponse},
      conflict:
        {"The Person cannot decline, and nothing is recorded: the event is a draft its organizer sees (reason not_published), or it took place, is settling up, done or cancelled (reason no_longer_open), or the Can't make it was drawn for a date the event no longer has, its expected_schedule_event_version not the event's schedule_event_version, or left out once a date set or a reschedule changed the date publishing set (reason date_changed), or the Person withdrew from it (reason withdrawn). The reasons are checked in that order",
         "application/json", DeclineParticipationConflict},
      unprocessable_entity:
        {"The event ID in the path, or the body, is not what is described here, or the acting Person does not exist (/acting_person_id). A Discord server (server) is a field described nowhere here, refused like any other. Nothing is recorded",
         "application/json", ValidationErrorResponse}
    ]

  # The web layer checks with Identity that the acting Person exists, then
  # Event Planning declines the participation of that Person.
  def decline_participation(%{body_params: request} = conn, _params) do
    %{event_id: event_id} = conn.private.open_api_spex.params

    input = %{
      event_id: event_id,
      acting_person_id: request.acting_person_id,
      expected_schedule_event_version: Map.get(request, :expected_schedule_event_version)
    }

    with :ok <- acting_person_exists(request.acting_person_id),
         {:ok, participation} <- Server.EventPlanning.decline_participation(input) do
      json(conn, %{
        event_id: participation.event_id.value,
        person_id: participation.person_id.value,
        status: Atom.to_string(participation.status)
      })
    else
      {:error, {:invalid, field_path, message}} ->
        pointer = "/" <> Enum.join(field_path, "/")
        ServerWeb.RenderValidationErrors.call(conn, [%{pointer: pointer, message: message}])

      {:error, reason} ->
        not_declined(conn, reason)
    end
  end

  defp not_declined(conn, :not_found) do
    conn
    |> put_status(:not_found)
    |> json(ServerWeb.ErrorJSON.render("404.json", %{}))
  end

  defp not_declined(conn, reason) do
    conn
    |> put_status(:conflict)
    |> json(%{errors: %{detail: not_declined_detail(reason), reason: Atom.to_string(reason)}})
  end

  defp not_declined_detail(:not_published),
    do: "The event is not published: it takes no decline while it is a draft."

  defp not_declined_detail(:no_longer_open),
    do: "The event no longer takes a decline: it took place, is settling up, done or cancelled."

  defp not_declined_detail(:date_changed), do: date_changed_detail()

  defp not_declined_detail(:withdrawn),
    do:
      "The Person withdrew from the event: they come back by declaring interest, while the event accepts new attendees, and cannot decline instead."

  operation :withdraw_participation,
    operation_id: "withdrawParticipation",
    summary: "Withdraw from a published event, the participant becoming Withdrawn",
    description:
      "Both clients may call it: the bot for the Person its interaction resolved (the Overview tab's Withdraw button), the web app for the Person of its signed-in session. A participant on the event's roster, Interested or Going, withdraws: it records ParticipantWithdrew, then RosterChanged, from which the bot tells the event's organizers and redraws its status card. The participation is kept, Withdrawn: they stay a participant, off the roster, and come back on their own by declaring interest (declareInterest) while the event accepts new attendees; confirmAttendance refuses them as not on the roster, and declineParticipation refuses them as withdrawn. A participant already Withdrawn is answered the same, and nothing more is recorded, so a repeat click reads as the first one did.",
    parameters: [event_id: @event_id_parameter],
    request_body:
      {"The participant withdrawing", "application/json", WithdrawParticipationRequest,
       required: true},
    responses: [
      ok:
        {"The participant is Withdrawn, off the event's roster: newly, or as they were already",
         "application/json", Participation},
      bad_request: {"The body is not valid JSON", "application/json", ErrorResponse},
      not_found:
        {"No event has this ID, or it is a draft the acting Person may not see: a draft is private to its organizers until it is published. Nothing is recorded",
         "application/json", ErrorResponse},
      conflict:
        {"The Person cannot withdraw, and nothing is recorded: the event is a draft its organizer sees (reason not_published), or it took place, is settling up, done or cancelled (reason no_longer_open), or the Person is not on its roster, with no participation or Declined (reason not_on_roster). The reasons are checked in that order",
         "application/json", WithdrawParticipationConflict},
      unprocessable_entity:
        {"The event ID in the path, or the body, is not what is described here, or the acting Person does not exist (/acting_person_id). A Discord server (server) is a field described nowhere here, refused like any other. Nothing is recorded",
         "application/json", ValidationErrorResponse}
    ]

  # The web layer checks with Identity that the acting Person exists, then
  # Event Planning withdraws that Person.
  def withdraw_participation(%{body_params: request} = conn, _params) do
    %{event_id: event_id} = conn.private.open_api_spex.params
    input = %{event_id: event_id, acting_person_id: request.acting_person_id}

    with :ok <- acting_person_exists(request.acting_person_id),
         {:ok, participation} <- Server.EventPlanning.withdraw_participation(input) do
      json(conn, %{
        event_id: participation.event_id.value,
        person_id: participation.person_id.value,
        status: Atom.to_string(participation.status)
      })
    else
      {:error, {:invalid, field_path, message}} ->
        pointer = "/" <> Enum.join(field_path, "/")
        ServerWeb.RenderValidationErrors.call(conn, [%{pointer: pointer, message: message}])

      {:error, reason} ->
        not_withdrawn(conn, reason)
    end
  end

  defp not_withdrawn(conn, :not_found) do
    conn
    |> put_status(:not_found)
    |> json(ServerWeb.ErrorJSON.render("404.json", %{}))
  end

  defp not_withdrawn(conn, reason) do
    conn
    |> put_status(:conflict)
    |> json(%{errors: %{detail: not_withdrawn_detail(reason), reason: Atom.to_string(reason)}})
  end

  defp not_withdrawn_detail(:not_published),
    do: "The event is not published: it has no roster to withdraw from while it is a draft."

  defp not_withdrawn_detail(:no_longer_open),
    do:
      "The event no longer takes a withdrawal: it took place, is settling up, done or cancelled."

  defp not_withdrawn_detail(:not_on_roster),
    do:
      "The Person is not on the event's roster, Interested or Going, so has nothing to withdraw from."

  operation :cancel,
    operation_id: "cancelEvent",
    summary: "Cancel an event before it took place, so that everyone knows it is off",
    description:
      "Both clients may call it: the bot for the Person its interaction resolved, the web app for the Person of its signed-in session. Only an organizer of the event may cancel it: being Discord server admin of its Discord server makes nobody an organizer. Cancelled is reachable from any status before Took place, a draft included. It records EventCancelled, from which the bot draws the event's forum post as cancelled: tagged Cancelled, closed and locked. An event cancelled already is answered as it is, and nothing more is recorded, so a retried request reads as the first one did. A cancel given only while the event is a draft (only_while_draft), as the bot sends for the confirmation it drew for a draft, is refused once the event was published, recording nothing, even when the publish commits while the cancel runs.",
    parameters: [event_id: @event_id_parameter],
    request_body:
      {"The Person cancelling the event", "application/json", CancelEventRequest, required: true},
    responses: [
      ok:
        {"The event is cancelled: newly, or as it was already. A draft cancelled has no forum_post; a published event keeps its own",
         "application/json", Event},
      bad_request: {"The body is not valid JSON", "application/json", ErrorResponse},
      forbidden:
        {"The acting Person does not organize the event, which they may see since it is published: only its organizers cancel it, whatever their role in its Discord server. Nothing is recorded",
         "application/json", ErrorResponse},
      not_found:
        {"No event has this ID, or it is a draft, cancelled or not, the acting Person may not see: a draft is private to its organizers until it is published. Nothing is recorded",
         "application/json", ErrorResponse},
      conflict:
        {"The event cannot be cancelled, and nothing is recorded: it took place, is settling up or done (reason already_took_place), or the cancel was given only while the event is a draft and it was published since (reason no_longer_a_draft). The reasons are checked in that order",
         "application/json", CancelEventConflict},
      unprocessable_entity:
        {"The event ID in the path, or the body, is not what is described here, or the acting Person does not exist (/acting_person_id). A Discord server (server) is a field described nowhere here, refused like any other. Nothing is recorded",
         "application/json", ValidationErrorResponse}
    ]

  # The web layer checks with Identity that the acting Person exists, then
  # Event Planning cancels for that Person.
  def cancel(%{body_params: request} = conn, _params) do
    %{event_id: event_id} = conn.private.open_api_spex.params

    input = %{
      event_id: event_id,
      acting_person_id: request.acting_person_id,
      only_while_draft: Map.get(request, :only_while_draft, false)
    }

    with :ok <- acting_person_exists(request.acting_person_id),
         {:ok, event} <- Server.EventPlanning.cancel_event(input) do
      json(conn, EventBody.event(event))
    else
      {:error, {:invalid, field_path, message}} ->
        pointer = "/" <> Enum.join(field_path, "/")
        ServerWeb.RenderValidationErrors.call(conn, [%{pointer: pointer, message: message}])

      {:error, reason} ->
        not_cancelled(conn, reason)
    end
  end

  defp not_cancelled(conn, :not_found) do
    conn
    |> put_status(:not_found)
    |> json(ServerWeb.ErrorJSON.render("404.json", %{}))
  end

  defp not_cancelled(conn, :not_an_organizer) do
    conn
    |> put_status(:forbidden)
    |> json(%{errors: %{detail: "Only the event's organizers may cancel it."}})
  end

  defp not_cancelled(conn, :already_took_place) do
    conn
    |> put_status(:conflict)
    |> json(%{
      errors: %{
        detail: "The event already took place: it can no longer be cancelled.",
        reason: "already_took_place"
      }
    })
  end

  defp not_cancelled(conn, :no_longer_a_draft) do
    conn
    |> put_status(:conflict)
    |> json(%{
      errors: %{
        detail:
          "The event is no longer a draft: it was published since, and the cancel was given only while it was a draft.",
        reason: "no_longer_a_draft"
      }
    })
  end

  operation :set_place,
    operation_id: "setPlace",
    summary:
      "Set the place of an event, change it or clear it, so that participants know where it happens",
    description:
      "Both clients may call it: the bot for the Person its interaction resolved, the web app for the Person of its signed-in session. Only an organizer of the event may set its place: being Discord server admin of its Discord server makes nobody an organizer. The place can be set, changed or cleared (null, or a blank string) on a draft, an event gauging interest, picking a date or scheduled. It records PlaceSet, from which the bot redraws the event's status card. The place the event already has, once trimmed, none included, is answered with the event as it is, and nothing more is recorded, so a retried request reads as the first one did.",
    parameters: [event_id: @event_id_parameter],
    request_body:
      {"The Person setting the place, and the place", "application/json", SetPlaceRequest,
       required: true},
    responses: [
      ok:
        {"The event, with its place as kept, trimmed, or null once cleared: newly, or as it was already",
         "application/json", Event},
      bad_request: {"The body is not valid JSON", "application/json", ErrorResponse},
      forbidden:
        {"The acting Person does not organize the event, which they may see since it is published: only its organizers set its place, whatever their role in its Discord server. Nothing is recorded",
         "application/json", ErrorResponse},
      not_found:
        {"No event has this ID, or it is a draft, cancelled or not, the acting Person may not see: a draft is private to its organizers until it is published. Nothing is recorded",
         "application/json", ErrorResponse},
      conflict:
        {"The place cannot be set, and nothing is recorded: the event took place, is settling up or done (reason already_took_place), or it is cancelled (reason already_cancelled)",
         "application/json", SetPlaceConflict},
      unprocessable_entity:
        {"The event ID in the path, or the body, is not what is described here, or the acting Person does not exist (/acting_person_id), or the place is over 1024 characters once trimmed (/place). A Discord server (server) is a field described nowhere here, refused like any other. Nothing is recorded",
         "application/json", ValidationErrorResponse}
    ]

  # The web layer checks with Identity that the acting Person exists, then
  # Event Planning sets the place for that Person.
  def set_place(%{body_params: request} = conn, _params) do
    %{event_id: event_id} = conn.private.open_api_spex.params

    input = %{
      event_id: event_id,
      acting_person_id: request.acting_person_id,
      place: request.place
    }

    with :ok <- acting_person_exists(request.acting_person_id),
         {:ok, event} <- Server.EventPlanning.set_place(input) do
      json(conn, EventBody.event(event))
    else
      {:error, {:invalid, field_path, message}} ->
        pointer = "/" <> Enum.join(field_path, "/")
        ServerWeb.RenderValidationErrors.call(conn, [%{pointer: pointer, message: message}])

      {:error, reason} ->
        place_not_set(conn, reason)
    end
  end

  defp place_not_set(conn, :not_found) do
    conn
    |> put_status(:not_found)
    |> json(ServerWeb.ErrorJSON.render("404.json", %{}))
  end

  defp place_not_set(conn, :not_an_organizer) do
    conn
    |> put_status(:forbidden)
    |> json(%{errors: %{detail: "Only the event's organizers may set its place."}})
  end

  defp place_not_set(conn, :already_took_place) do
    conn
    |> put_status(:conflict)
    |> json(%{
      errors: %{
        detail: "The event already took place: its place can no longer be set.",
        reason: "already_took_place"
      }
    })
  end

  defp place_not_set(conn, :already_cancelled) do
    conn
    |> put_status(:conflict)
    |> json(%{
      errors: %{
        detail: "The event is cancelled: its place can no longer be set.",
        reason: "already_cancelled"
      }
    })
  end

  operation :set_date,
    operation_id: "setDate",
    summary:
      "Set the date of an event gauging interest or picking a date, fixing it for good: the event is scheduled",
    description:
      "Both clients may call it: the bot for the Person its interaction resolved, the web app for the Person of its signed-in session. Only an organizer of the event may set its date: being Discord server admin of its Discord server makes nobody an organizer. The date is stated as a draft's is, on the wall clock of an IANA time zone, and replaces any tentative date the event had, for good: the event becomes scheduled, and its schedule is no longer tentative. It records EventScheduled, from which the bot draws the event's post as scheduled and asks everyone interested to confirm. A second set date of the same event is refused as already scheduled.",
    parameters: [event_id: @event_id_parameter],
    request_body:
      {"The Person setting the date, and the date", "application/json", SetDateRequest,
       required: true},
    responses: [
      ok: {"The event, scheduled with the date set", "application/json", Event},
      bad_request: {"The body is not valid JSON", "application/json", ErrorResponse},
      forbidden:
        {"The acting Person does not organize the event, which they may see since it is published: only its organizers set its date, whatever their role in its Discord server. Nothing is recorded",
         "application/json", ErrorResponse},
      not_found:
        {"No event has this ID, or it is a draft, cancelled or not, the acting Person may not see: a draft is private to its organizers until it is published. Nothing is recorded",
         "application/json", ErrorResponse},
      conflict:
        {"The date cannot be set, and nothing is recorded: the event is a draft (reason not_published), its date is fixed already (reason already_scheduled), it took place, is settling up or done (reason already_took_place), or it is cancelled (reason already_cancelled)",
         "application/json", SetDateConflict},
      unprocessable_entity:
        {"The event ID in the path, or the body, is not what is described here, or the acting Person does not exist (/acting_person_id), or the schedule breaks a rule: a day the calendar does not have, a time the zone's clocks skip or a start before the current instant (/schedule/starts_at_local), a time zone the server does not know (/schedule/time_zone). A Discord server (server) is a field described nowhere here, refused like any other. Nothing is recorded",
         "application/json", ValidationErrorResponse}
    ]

  # The web layer checks with Identity that the acting Person exists, then
  # Event Planning sets the date for that Person.
  def set_date(%{body_params: request} = conn, _params) do
    %{event_id: event_id} = conn.private.open_api_spex.params

    input = %{
      event_id: event_id,
      acting_person_id: request.acting_person_id,
      schedule: request.schedule
    }

    with :ok <- acting_person_exists(request.acting_person_id),
         {:ok, event} <- Server.EventPlanning.set_date(input) do
      json(conn, EventBody.event(event))
    else
      {:error, {:invalid, field_path, message}} ->
        pointer = "/" <> Enum.join(field_path, "/")
        ServerWeb.RenderValidationErrors.call(conn, [%{pointer: pointer, message: message}])

      {:error, reason} ->
        date_not_set(conn, reason)
    end
  end

  defp date_not_set(conn, :not_found) do
    conn
    |> put_status(:not_found)
    |> json(ServerWeb.ErrorJSON.render("404.json", %{}))
  end

  defp date_not_set(conn, :not_an_organizer) do
    conn
    |> put_status(:forbidden)
    |> json(%{errors: %{detail: "Only the event's organizers may set its date."}})
  end

  defp date_not_set(conn, reason)
       when reason in [
              :not_published,
              :already_scheduled,
              :already_took_place,
              :already_cancelled
            ] do
    conn
    |> put_status(:conflict)
    |> json(%{errors: %{detail: date_conflict_detail(reason), reason: Atom.to_string(reason)}})
  end

  defp date_conflict_detail(:not_published),
    do:
      "The event is a draft: it gets its date by being drafted with it, and is published with it."

  defp date_conflict_detail(:already_scheduled),
    do: "The event is scheduled already: its date is fixed."

  defp date_conflict_detail(:already_took_place),
    do: "The event already took place: its date can no longer be set."

  defp date_conflict_detail(:already_cancelled),
    do: "The event is cancelled: its date can no longer be set."

  operation :reschedule,
    operation_id: "rescheduleEvent",
    summary: "Reschedule a scheduled event, moving its date",
    description:
      "Both clients may call it: the bot for the Person its interaction resolved, the web app for the Person of its signed-in session. Only an organizer of the event may reschedule it: being Discord server admin of its Discord server makes nobody an organizer. The new date is stated as a draft's is, on the wall clock of an IANA time zone. The event stays scheduled with the new date, and every participant who was Going is Interested again, in their place on the roster, since their confirmation was for the old date. It records EventRescheduled (the new and the previous schedule, and who was Going), then RosterChanged when anyone was Going, from which the bot draws the event's post with the new date and asks everyone Interested to confirm again. The date the event already has stores and records nothing, those Going staying Going, and is answered with the event as it is, so a retried request is harmless, even once its start has passed. A start before the current instant is refused only for a date that moves the start instant or the duration, and is checked after the event: the same moment in another time zone is stored while the event is still scheduled, its start passed or not.",
    parameters: [event_id: @event_id_parameter],
    request_body:
      {"The Person rescheduling the event, and the new date", "application/json",
       RescheduleEventRequest, required: true},
    responses: [
      ok: {"The event, scheduled with its new date", "application/json", Event},
      bad_request: {"The body is not valid JSON", "application/json", ErrorResponse},
      forbidden:
        {"The acting Person does not organize the event, which they may see since it is published: only its organizers reschedule it, whatever their role in its Discord server. Nothing is recorded",
         "application/json", ErrorResponse},
      not_found:
        {"No event has this ID, or it is a draft, cancelled or not, the acting Person may not see: a draft is private to its organizers until it is published. Nothing is recorded",
         "application/json", ErrorResponse},
      conflict:
        {"The event cannot be rescheduled, and nothing is recorded: it is a draft (reason not_published), it gauges interest or picks a date, its date not set yet (reason not_scheduled), it took place, is settling up or done (reason already_took_place), or it is cancelled (reason already_cancelled)",
         "application/json", RescheduleEventConflict},
      unprocessable_entity:
        {"The event ID in the path, or the body, is not what is described here, or the acting Person does not exist (/acting_person_id), or the schedule breaks a rule: a day the calendar does not have, a time the zone's clocks skip or, for a date that moves the start instant or the duration, a start before the current instant (/schedule/starts_at_local), a time zone the server does not know (/schedule/time_zone). A Discord server (server) is a field described nowhere here, refused like any other. Nothing is recorded",
         "application/json", ValidationErrorResponse}
    ]

  # The web layer checks with Identity that the acting Person exists, then
  # Event Planning reschedules the event for that Person.
  def reschedule(%{body_params: request} = conn, _params) do
    %{event_id: event_id} = conn.private.open_api_spex.params

    input = %{
      event_id: event_id,
      acting_person_id: request.acting_person_id,
      schedule: request.schedule
    }

    with :ok <- acting_person_exists(request.acting_person_id),
         {:ok, event} <- Server.EventPlanning.reschedule_event(input) do
      json(conn, EventBody.event(event))
    else
      {:error, {:invalid, field_path, message}} ->
        pointer = "/" <> Enum.join(field_path, "/")
        ServerWeb.RenderValidationErrors.call(conn, [%{pointer: pointer, message: message}])

      {:error, reason} ->
        not_rescheduled(conn, reason)
    end
  end

  defp not_rescheduled(conn, :not_found) do
    conn
    |> put_status(:not_found)
    |> json(ServerWeb.ErrorJSON.render("404.json", %{}))
  end

  defp not_rescheduled(conn, :not_an_organizer) do
    conn
    |> put_status(:forbidden)
    |> json(%{errors: %{detail: "Only the event's organizers may reschedule it."}})
  end

  defp not_rescheduled(conn, reason)
       when reason in [:not_published, :not_scheduled, :already_took_place, :already_cancelled] do
    conn
    |> put_status(:conflict)
    |> json(%{
      errors: %{detail: reschedule_conflict_detail(reason), reason: Atom.to_string(reason)}
    })
  end

  defp reschedule_conflict_detail(:not_published),
    do:
      "The event is a draft: it gets its date by being drafted with it, and is published with it."

  defp reschedule_conflict_detail(:not_scheduled),
    do: "The event is not scheduled yet: its date is set with Set date, not moved."

  defp reschedule_conflict_detail(:already_took_place),
    do: "The event already took place: its date can no longer be moved."

  defp reschedule_conflict_detail(:already_cancelled),
    do: "The event is cancelled: its date can no longer be moved."

  operation :record_forum_post,
    operation_id: "recordEventForumPost",
    summary: "Record the forum post the bot created for a published event",
    description:
      "The first post recorded wins: the same post again changes nothing, another is refused. Nothing reacts to it, so no domain event is recorded.",
    parameters: [event_id: @event_id_parameter],
    request_body:
      {"The forum post the bot created", "application/json", RecordEventForumPostRequest,
       required: true},
    responses: [
      ok:
        {"The event, with the post recorded: this one, or the same one recorded before, which a retry gets",
         "application/json", Event},
      bad_request: {"The body is not valid JSON", "application/json", ErrorResponse},
      forbidden:
        {"The client is not the bot, which alone creates forum posts: nothing is recorded",
         "application/json", ErrorResponse},
      not_found: {"No event has this ID", "application/json", ErrorResponse},
      unprocessable_entity:
        {"The event ID in the path, or the body, is not what is described here, naming the field. Nothing is recorded",
         "application/json", ValidationErrorResponse},
      conflict:
        {"Another post is recorded already, which stays (read the event to learn which), or the event is a draft, which has no post. Nothing is recorded",
         "application/json", ErrorResponse}
    ]

  # The bot alone creates forum posts.
  def record_forum_post(%{body_params: request} = conn, _params) do
    %{event_id: event_id} = conn.private.open_api_spex.params

    case Server.EventPlanning.record_forum_post(%{event_id: event_id, post_id: request.post_id}) do
      {:ok, event} ->
        json(conn, EventBody.event(event))

      {:error, :not_found} ->
        conn
        |> put_status(:not_found)
        |> json(ServerWeb.ErrorJSON.render("404.json", %{}))

      {:error, {:invalid, field_path, message}} ->
        pointer = "/" <> Enum.join(field_path, "/")
        ServerWeb.RenderValidationErrors.call(conn, [%{pointer: pointer, message: message}])

      {:error, reason} when reason in [:another_post_recorded, :not_published] ->
        conn
        |> put_status(:conflict)
        |> json(ServerWeb.ErrorJSON.render("409.json", %{}))
    end
  end

  # ServerWeb.RequireApiToken assigned the client.
  defp require_bot(%{assigns: %{api_client: :bot}} = conn, _opts), do: conn

  defp require_bot(conn, _opts) do
    conn
    |> put_status(:forbidden)
    |> json(ServerWeb.ErrorJSON.render("403.json", %{}))
    |> halt()
  end
end
