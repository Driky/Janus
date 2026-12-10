defmodule Bot.Discord.Infrastructure.TalliedServer do
  @moduledoc """
  The calls of the server port (`Bot.Discord.Application.Server`)
  configured under `:server` in `config/config.exs` that the update of a
  status card makes, the drawing of the whole post it may hand over to
  included: `get_event/2` and `record_forum_post/2`. Each event they
  answer with has its Discord server noted in
  `Bot.Discord.Infrastructure.RedrawTally`; they are no Discord requests,
  and none is counted.

  It implements no other call of the port, so it is only ever passed to
  those use cases, by `Bot.Discord.Infrastructure.EventPosts`.
  """

  alias Bot.Discord.Application.Server
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Infrastructure.RedrawTally

  @doc "The server port's `get_event/2`, the event's Discord server noted."
  @spec get_event(String.t(), String.t() | nil) ::
          {:ok, Event.t()} | {:error, Server.read_failure()}
  def get_event(event_id, person_id),
    do: RedrawTally.event_read(server().get_event(event_id, person_id))

  @doc "The server port's `record_forum_post/2`, the event's Discord server noted."
  @spec record_forum_post(String.t(), String.t()) ::
          {:ok, Event.t()} | {:error, Server.record_failure()}
  def record_forum_post(event_id, post_id),
    do: RedrawTally.event_read(server().record_forum_post(event_id, post_id))

  defp server, do: Application.fetch_env!(:bot, :server)
end
