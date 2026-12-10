defmodule Bot.Discord.Infrastructure.TalliedServer do
  @moduledoc """
  The port of the server calls an event's post is drawn and its status
  card updated with (`Bot.Discord.Application.EventPostServer`), over the
  server port configured under `:server` in `config/config.exs`. Each
  event they answer with has its Discord server noted in
  `Bot.Discord.Infrastructure.RedrawTally`; they are no Discord requests,
  and none is counted. `Bot.Discord.Infrastructure.EventPosts` passes it
  to the update of a status card.
  """

  @behaviour Bot.Discord.Application.EventPostServer

  alias Bot.Discord.Infrastructure.RedrawTally

  @impl true
  def get_event(event_id, person_id),
    do: RedrawTally.event_read(server().get_event(event_id, person_id))

  @impl true
  def record_forum_post(event_id, post_id),
    do: RedrawTally.event_read(server().record_forum_post(event_id, post_id))

  defp server, do: Application.fetch_env!(:bot, :server)
end
