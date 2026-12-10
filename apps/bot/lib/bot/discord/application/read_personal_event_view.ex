defmodule Bot.Discord.Application.ReadPersonalEventView do
  @moduledoc """
  Reads the personal event view of the acting Person for an event,
  through the server: the event as they may see it, their participation
  status and the event's roster.
  """

  alias Bot.Discord.Application.Server
  alias Bot.Discord.Domain.PersonalEventView

  @doc """
  Runs the use case with `server`, an implementation of
  `Bot.Discord.Application.Server`, for the event `event_id` and the
  Person `person`.
  """
  @spec run(module(), String.t(), Server.resolved_person()) ::
          {:ok, PersonalEventView.t()} | {:error, Server.read_failure()}
  def run(server, event_id, %{person_id: person_id}),
    do: server.get_personal_event_view(event_id, person_id)
end
