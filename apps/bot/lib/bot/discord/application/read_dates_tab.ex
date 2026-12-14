defmodule Bot.Discord.Application.ReadDatesTab do
  @moduledoc """
  Reads what the Dates tab of the personal event view shows, through the
  server: the event as the acting Person may see it, and its current date
  poll as they read it, with its tally and their own answers, nil for an
  event on which no poll was ever opened.

  An event picking a date comes with its poll already, read for the
  Person. Any other event is read with its poll in a second call: a
  scheduled, cancelled or past event still has the poll it was picking a
  date with, and one gauging interest has none.
  """

  alias Bot.Discord.Application.Server
  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.Event

  @doc """
  Runs the use case with `server`, an implementation of
  `Bot.Discord.Application.Server`, for the event `event_id` and the
  Person `person`.
  """
  @spec run(module(), String.t(), Server.resolved_person()) ::
          {:ok, {Event.t(), DatePoll.t() | nil}} | {:error, Server.read_failure()}
  def run(server, event_id, %{person_id: person_id}) do
    with {:ok, event} <- server.get_event(event_id, person_id),
         do: with_poll(server, event, person_id)
  end

  defp with_poll(_server, %Event{date_poll: %DatePoll{} = poll} = event, _person_id),
    do: {:ok, {event, poll}}

  defp with_poll(server, %Event{} = event, person_id) do
    case server.get_date_poll(event.event_id, person_id) do
      {:ok, poll} -> {:ok, {event, poll}}
      {:error, :no_poll} -> {:ok, {event, nil}}
      {:error, reason} -> {:error, reason}
    end
  end
end
