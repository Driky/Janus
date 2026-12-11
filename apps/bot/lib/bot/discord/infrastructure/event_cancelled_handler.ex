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

  @impl true
  def handle_event(%EventCancelled{data: %{event_id: event_id}}) do
    EventPosts.draw(event_id)
  end
end
