defmodule Bot.Discord.Infrastructure.EventCancelledHandler do
  @moduledoc """
  The handler of `EventCancelled`: an event was cancelled, so the bot
  draws its forum post (`Bot.Discord.Infrastructure.EventPosts`), which
  redraws the status card to say the event is off, with no Interested
  button, gives the post the Cancelled tag, then closes and locks it.
  """

  @behaviour Bot.Discord.Infrastructure.DomainEventHandler

  alias Bot.Discord.Infrastructure.EventPosts
  alias Janus.Client.EventCancelled

  require Logger

  @impl true
  def handle_event(%EventCancelled{data: %{event_id: event_id}}) do
    with {:error, failure} = failed <- EventPosts.draw(event_id) do
      Logger.error(
        "Drawing the forum post of cancelled event #{event_id} failed: " <>
          "#{EventPosts.describe(failure)}. The organizer's Refresh on the setup card draws it again."
      )

      failed
    end
  end

  def handle_event(_domain_event), do: :ok
end
