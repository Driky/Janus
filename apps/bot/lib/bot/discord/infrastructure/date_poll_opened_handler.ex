defmodule Bot.Discord.Infrastructure.DatePollOpenedHandler do
  @moduledoc """
  The handler of `DatePollOpened`: an organizer opened a date poll on an
  event gauging interest, which cleared its tentative date and made it
  picking a date, or on one picking a date whose poll closed, which the
  new one replaces, so the bot draws its whole post
  (`Bot.Discord.Application.DrawEventPost`, run by
  `Bot.Discord.Infrastructure.EventPosts`): the post gets the Picking a
  date tag, and its status card shows the poll where it showed the date,
  its date options, each in the poll's zone and the viewer's with its
  tally, its deadline and the Vote button. The draw reads the event as the
  server gives it now, its current poll with it, so a replay, a retry or a
  second bot of an overlapping deploy draws the same post again, and one
  handled once the event moved on (its date set, cancelled) draws what it is
  then. Every other domain event is left alone.

  **Critical**: the drawing gives the post its Picking a date tag, which
  no later domain event of the Event redraws (a `RosterChanged` only
  edits the status card), and when nobody clicks the post, no later
  domain event would show the poll on the card either. So a failure is
  logged here as an error, with what fixes it, and returned: the
  dispatcher freezes the Event, and the server retries this domain event
  with a growing delay until the draw succeeds. Meanwhile the organizer's
  Refresh on the setup card draws the whole post. What leaves nothing to
  draw is no failure: an event the server no longer shows, or a post a
  moderator deleted.
  """

  @behaviour Bot.Discord.Infrastructure.DomainEventHandler

  alias Bot.Discord.Infrastructure.EventPosts
  alias Janus.Client.DatePollOpened

  require Logger

  @impl true
  def critical?, do: true

  @impl true
  def handle_event(%DatePollOpened{data: %{event_id: event_id}}) do
    with {:error, failure} = failed <- EventPosts.draw(event_id) do
      Logger.error(
        "Drawing the forum post of event #{event_id}, whose date poll was opened, failed: " <>
          "#{EventPosts.describe(failure)}. Meanwhile the organizer's Refresh on the setup " <>
          "card draws it."
      )

      failed
    end
  end

  def handle_event(_domain_event), do: :ok
end
