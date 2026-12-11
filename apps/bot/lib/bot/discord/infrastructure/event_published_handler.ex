defmodule Bot.Discord.Infrastructure.EventPublishedHandler do
  @moduledoc """
  The handler of `EventPublished`: an event was published, so the bot
  draws its forum post (`Bot.Discord.Infrastructure.EventPosts`), which
  creates it with its status card and tag in the forum fixed at publish,
  and records it. Every other domain event is left alone.

  A run converges, so the handler is idempotent: a second delivery, or a
  second bot of an overlapping deploy, finds the post recorded, or by its
  post marker, and redraws it. The draw's outcomes with nothing to draw
  (the event is not published, or its post is gone) return `:ok`, so
  they never freeze the Event.

  It is critical (see `Bot.Discord.Infrastructure.DomainEventHandler`):
  skipping a failed draw loses the post for good in practice. No later
  domain event of the Event comes without the post, since a
  `RosterChanged` needs a click on its Interested button (no web client
  declares interest yet), so only the organizer's Refresh on the setup
  card, while they still have that ephemeral card, or a cancel would
  draw it. A failure is logged here, with what fixes it, and returned,
  so the dispatcher logs and counts it and the stream freezes the Event:
  it holds back the Event's later stream messages while the server
  retries this domain event with a growing delay, and alerts the Janus
  admin when the failure lasts (see the design's Holding back and
  Handler failures). A lasting cause, such as a tag renamed or a
  permission missing, heals on the next retry once `/setup` is run
  again. The organizer's Refresh still draws the whole post of every
  published event, recorded or not, in the meantime.
  """

  @behaviour Bot.Discord.Infrastructure.DomainEventHandler

  alias Bot.Discord.Infrastructure.EventPosts
  alias Janus.Client.EventPublished

  require Logger

  @impl true
  def critical?, do: true

  @impl true
  def handle_event(%EventPublished{data: %{event_id: event_id}}) do
    case EventPosts.draw(event_id) do
      {:error, {:no_status_tag, _status}} -> :ok
      drawn -> logged(drawn, event_id)
    end
  end

  def handle_event(_domain_event), do: :ok

  defp logged(drawn, event_id) do
    with {:error, failure} = failed <- drawn do
      Logger.error(
        "Drawing the forum post of event #{event_id} failed: #{EventPosts.describe(failure)}. " <>
          "The organizer's Refresh on the setup card draws it again."
      )

      failed
    end
  end
end
