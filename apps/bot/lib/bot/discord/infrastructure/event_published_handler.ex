defmodule Bot.Discord.Infrastructure.EventPublishedHandler do
  @moduledoc """
  The handler of `EventPublished`: an event was published, so the bot
  draws its forum post (`Bot.Discord.Infrastructure.EventPosts`), which
  creates it with its status card and tag in the forum fixed at publish,
  and records it. Every other domain event is left alone.

  A run converges, so the handler is idempotent: a second delivery, or a
  second bot of an overlapping deploy, finds the post recorded, or by its
  post marker, and redraws it. A failure is logged here, with what fixes
  it, and returned, so the dispatcher logs and counts it and the stream
  moves on (see the design's Handler failures). The organizer's Refresh
  on the setup card is what draws a post this handler failed to draw,
  whether the post was recorded or not: Refresh draws the whole post of
  every published event. A `RosterChanged` edits the status card of a
  post recorded and draws the whole post of an event with none, and so
  does an `InterestDeclared` before the Person follows it, but so far
  only a declaration of interest records either, which needs the
  Interested button of a post already drawn, or a web client that
  declares interest, which does not exist yet, so neither repairs a post
  that was never drawn. An `EventCancelled` draws the whole post
  too, finding or creating it, so a published event cancelled later gets
  its post then (`Bot.Discord.Infrastructure.EventCancelledHandler`).
  """

  @behaviour Bot.Discord.Infrastructure.DomainEventHandler

  alias Bot.Discord.Infrastructure.EventPosts
  alias Janus.Client.EventPublished

  require Logger

  @impl true
  def handle_event(%EventPublished{data: %{event_id: event_id}}) do
    with {:error, failure} = failed <- EventPosts.draw(event_id) do
      Logger.error(
        "Drawing the forum post of event #{event_id} failed: #{EventPosts.describe(failure)}. " <>
          "The organizer's Refresh on the setup card draws it again."
      )

      failed
    end
  end

  def handle_event(_domain_event), do: :ok
end
