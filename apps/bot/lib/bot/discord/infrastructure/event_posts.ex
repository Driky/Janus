defmodule Bot.Discord.Infrastructure.EventPosts do
  @moduledoc """
  Runs `Bot.Discord.Application.DrawEventPost` with the ports configured
  under `:event_post` in `config/config.exs` (the server port, the forums
  and forum posts ports, and the delay before its one retry), for every
  caller: the `EventPublished` handler, and a setup card's Refresh and
  Publish, which repair a post the handler could not draw.

  It logs, once for every caller, what only the log can say: a post
  recorded that a moderator deleted, which the bot leaves be.
  """

  alias Bot.Discord.Application.DrawEventPost

  require Logger

  @doc """
  Draws the post of the event `event_id`: `:ok` once it is drawn, or when
  there is nothing to draw (the event is not published, or its post is
  gone, which this logs), or why the run failed.
  """
  @spec draw(String.t()) :: :ok | {:error, DrawEventPost.failure()}
  def draw(event_id) do
    case DrawEventPost.run(ports(), event_id) do
      {:ok, {:post_gone, post_id}} ->
        Logger.warning(
          "The forum post #{post_id} of event #{event_id} is gone from Discord (a moderator " <>
            "deleted it or its status card), so the bot leaves it be: the server keeps the " <>
            "first post recorded, and replacing a deleted event post is not built yet."
        )

        :ok

      {:ok, _outcome} ->
        :ok
    end
  end

  defp ports do
    config = Application.fetch_env!(:bot, :event_post)

    %{
      server: Application.fetch_env!(:bot, :server),
      forums: Keyword.fetch!(config, :forums),
      posts: Keyword.fetch!(config, :forum_posts),
      retry_delay: Keyword.fetch!(config, :retry_delay)
    }
  end
end
