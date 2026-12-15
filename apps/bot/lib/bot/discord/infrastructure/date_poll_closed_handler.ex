defmodule Bot.Discord.Infrastructure.DatePollClosedHandler do
  @moduledoc """
  The handler of `DatePollClosed`: an event's date poll closed, once and
  for good, so the bot draws the event's whole post
  (`Bot.Discord.Application.DrawEventPost`, run by
  `Bot.Discord.Infrastructure.EventPosts`): its status card says that the
  poll is closed and that the organizers pick the date, where it said
  until when to vote, with its final tally and no Vote button. The draw reads
  the event as the server gives it now, its current poll with it, so a
  replay, a retry or a second bot of an overlapping deploy draws the same
  post again, and one handled once the event moved on (its date set,
  cancelled) draws what it is then, whatever closed the poll. Every other
  domain event is left alone.

  **Critical**: an event whose poll closed with no date chosen waits for
  its organizers, so no later domain event of the Event is sure to come,
  and a failed draw skipped would leave the card asking for votes the
  server refuses. So a failure is logged here as an error, with what fixes
  it, and returned: the dispatcher freezes the Event, and the server
  retries this domain event with a growing delay until the draw succeeds.
  Meanwhile the organizer's Refresh on the setup card draws the whole
  post. What leaves nothing to draw is no failure: an event the server no
  longer shows, or a post a moderator deleted.
  """

  @behaviour Bot.Discord.Infrastructure.DomainEventHandler

  alias Bot.Discord.Infrastructure.EventPosts
  alias Janus.Client.DatePollClosed

  require Logger

  @impl true
  def critical?, do: true

  @impl true
  def handle_event(%DatePollClosed{data: %{reason: "deadline"}} = closed) do
    with {:ok, _outcome} <-
           EventPosts.notify_poll_closed(%{
             envelope_id: closed.id,
             event_id: closed.data.event_id,
             event_version: closed.event_version,
             date_poll_id: closed.data.date_poll_id
           }),
         do: :ok
  end

  def handle_event(%DatePollClosed{data: %{event_id: event_id}}) do
    with {:error, failure} = failed <- EventPosts.draw(event_id) do
      Logger.error(
        "Drawing the forum post of event #{event_id}, whose date poll closed, failed: " <>
          "#{EventPosts.describe(failure)}. Meanwhile the organizer's Refresh on the setup " <>
          "card draws it."
      )

      failed
    end
  end

  def handle_event(_domain_event), do: :ok
end
