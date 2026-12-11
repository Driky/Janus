defmodule Bot.Discord.Infrastructure.EventArchivedHandler do
  @moduledoc """
  The handler of `EventArchived`: an event that took place with no
  expenses is done, over for good, so the bot draws its forum post
  (`Bot.Discord.Infrastructure.EventPosts`), which redraws the status card
  to say it took place, with no Interested button, gives the post the Done
  tag, then closes and locks it, as `EventCancelled`'s handler does for an
  event that is off.
  """

  @behaviour Bot.Discord.Infrastructure.DomainEventHandler

  alias Bot.Discord.Infrastructure.EventPosts
  alias Janus.Client.EventArchived

  @impl true
  def handle_event(%EventArchived{data: %{event_id: event_id}}), do: EventPosts.draw(event_id)

  def handle_event(_domain_event), do: :ok
end
