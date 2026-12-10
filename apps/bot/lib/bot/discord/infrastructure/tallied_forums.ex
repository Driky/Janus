defmodule Bot.Discord.Infrastructure.TalliedForums do
  @moduledoc """
  The forums port (`Bot.Discord.Application.Forums`) configured under
  `:event_post` in `config/config.exs`, each call counted in
  `Bot.Discord.Infrastructure.RedrawTally` as the one Discord request it
  makes, refused or not, but `bot_user_id/0`, which reads Nostrum's cache
  and makes none.
  """

  @behaviour Bot.Discord.Application.Forums

  alias Bot.Discord.Infrastructure.RedrawTally

  @impl true
  def fetch_forum(forum_id), do: RedrawTally.request(forums().fetch_forum(forum_id))

  @impl true
  def bot_user_id, do: forums().bot_user_id()

  @impl true
  def put_overwrite(forum_id, overwrite),
    do: RedrawTally.request(forums().put_overwrite(forum_id, overwrite))

  @impl true
  def set_tags(forum_id, tags), do: RedrawTally.request(forums().set_tags(forum_id, tags))

  @impl true
  def set_flags(forum_id, flags), do: RedrawTally.request(forums().set_flags(forum_id, flags))

  defp forums, do: Keyword.fetch!(Application.fetch_env!(:bot, :event_post), :forums)
end
