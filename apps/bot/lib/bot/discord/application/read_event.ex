defmodule Bot.Discord.Application.ReadEvent do
  @moduledoc """
  Reads an event as the acting Person may see it, through the server: a
  draft only its organizers see.
  """

  alias Bot.Discord.Application.Server
  alias Bot.Discord.Domain.Event

  @doc """
  Runs the use case with `server`, an implementation of
  `Bot.Discord.Application.Server`, for the event `event_id` and the
  Person `person`.
  """
  @spec run(module(), String.t(), Server.resolved_person()) ::
          {:ok, Event.t()} | {:error, Server.read_failure()}
  def run(server, event_id, %{person_id: person_id}), do: server.get_event(event_id, person_id)
end
