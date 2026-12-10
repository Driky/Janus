defmodule ServerWeb.PersonalEventViewController do
  use ServerWeb, :controller
  use OpenApiSpex.ControllerSpecs

  require Logger

  alias OpenApiSpex.Schema
  alias ServerWeb.EventBody
  alias ServerWeb.Schemas.ErrorResponse
  alias ServerWeb.Schemas.PersonalEventView
  alias ServerWeb.Schemas.ValidationErrorResponse

  plug OpenApiSpex.Plug.CastAndValidate, render_error: ServerWeb.RenderValidationErrors

  operation :show,
    operation_id: "getPersonalEventView",
    summary: "Read the personal event view of the acting Person for an event",
    description:
      "Both clients may call it: the bot for the Person its interaction resolved (the status card's Details button), the web app for the Person of its signed-in session. Unlike getEvent, it is always for a Person, since it gives their own status. The event is found as getEvent finds it: a draft only its organizers see.",
    parameters: [
      event_id: [
        in: :path,
        required: true,
        description: "The event's internal ID (EventId), a UUIDv7.",
        schema: %Schema{type: :string, format: :uuid}
      ],
      acting_person_id: [
        in: :query,
        required: true,
        description:
          "The internal ID of the Person whose view it is (PersonId, never a Discord ID).",
        schema: %Schema{type: :string, format: :uuid}
      ]
    ],
    responses: [
      ok:
        {"The event as the acting Person may see it, their status in it and its roster",
         "application/json", PersonalEventView},
      not_found:
        {"No event has this ID, or it is a draft the acting Person may not see: a draft is private to its organizers until it is published",
         "application/json", ErrorResponse},
      unprocessable_entity:
        {"The event ID or the acting Person ID is not a UUID, the acting Person ID is missing, or the acting Person does not exist",
         "application/json", ValidationErrorResponse}
    ]

  # The web layer checks with Identity that the acting Person exists, asks
  # Event Planning for the view, then asks Identity who the participants
  # on the roster are: neither context calls the other. CastAndValidate
  # leaves the parameters, cast by the spec, in
  # conn.private.open_api_spex.params under atom keys.
  def show(conn, _params) do
    %{event_id: event_id, acting_person_id: acting_person_id} = conn.private.open_api_spex.params

    with :ok <- acting_person_exists(acting_person_id),
         {:ok, view} <-
           Server.EventPlanning.get_personal_event_view(%{
             event_id: event_id,
             acting_person_id: acting_person_id
           }) do
      json(conn, %{
        event: EventBody.event(view.event),
        participation_status: participation_status(view.participation),
        roster: roster(event_id, view.roster)
      })
    else
      {:error, :not_found} ->
        conn
        |> put_status(:not_found)
        |> json(ServerWeb.ErrorJSON.render("404.json", %{}))

      {:error, :no_such_person} ->
        ServerWeb.RenderValidationErrors.call(conn, [
          %{pointer: "/acting_person_id", message: "no Person has this ID"}
        ])
    end
  end

  defp acting_person_exists(acting_person_id) do
    if Server.Identity.person_exists?(acting_person_id),
      do: :ok,
      else: {:error, :no_such_person}
  end

  defp participation_status(nil), do: nil
  defp participation_status(participation), do: Atom.to_string(participation.status)

  # Identity says who the participants are, in the roster's order. A
  # PersonId no Person has any more (a merge of two Persons will leave one
  # gone) is left out here, logged, so the view is still answered.
  defp roster(event_id, participations) do
    status_by_person_id = Map.new(participations, &{&1.person_id.value, &1.status})
    person_ids = Enum.map(participations, & &1.person_id.value)
    persons = Server.Identity.persons(person_ids)
    warn_of_gone_participants(event_id, person_ids -- Enum.map(persons, & &1.id.value))

    Enum.map(persons, fn person ->
      person
      |> EventBody.person()
      |> Map.put(:status, Atom.to_string(Map.fetch!(status_by_person_id, person.id.value)))
    end)
  end

  defp warn_of_gone_participants(_event_id, []), do: :ok

  defp warn_of_gone_participants(event_id, gone) do
    Logger.warning(
      "Event #{event_id} has participants on its roster no Person has any more, left out " <>
        "of its personal event view: " <> Enum.join(gone, ", ")
    )
  end
end
