defmodule Bot.Discord.Infrastructure.InterestDeclaredHandler do
  @moduledoc """
  The handler of `InterestDeclared`: a Person is on an event's roster,
  Interested, so the bot draws the event's forum post again
  (`Bot.Discord.Infrastructure.EventPosts`), whose status card shows the
  count the server gives now. Every other domain event is left alone.

  A run converges on the event's current state, so the handler is
  idempotent, and a redraw counts every declaration made before it. A
  failure is logged here, with what fixes it, and returned, so the
  dispatcher logs and counts it and the stream moves on (see the design's
  Handler failures). Until later handlers touch the event, the next
  declaration of interest in it, or the organizer's Refresh on the setup
  card, is what redraws the card.
  """

  @behaviour Bot.Discord.Infrastructure.DomainEventHandler

  alias Bot.Discord.Infrastructure.EventPosts
  alias Janus.Client.InterestDeclared

  require Logger

  @impl true
  def handle_event(%InterestDeclared{data: %{event_id: event_id}}) do
    with {:error, failure} = failed <- EventPosts.draw(event_id) do
      Logger.error(
        "Redrawing the forum post of event #{event_id} after a declaration of interest " <>
          "failed: #{EventPosts.describe(failure)}. The next declaration of interest in the " <>
          "event, or the organizer's Refresh on the setup card, redraws it."
      )

      failed
    end
  end

  def handle_event(_domain_event), do: :ok
end
