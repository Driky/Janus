defmodule Bot.Discord.Infrastructure.EventPosts do
  @moduledoc """
  Runs `Bot.Discord.Application.DrawEventPost` with the ports configured
  under `:event_post` in `config/config.exs` (the server port, the forums
  and forum posts ports, and the delay before its one retry), for every
  caller: the `EventPublished` handler, and a setup card's Refresh and
  Publish, which repair a post the handler could not draw.

  It logs, once for every caller, what only the log can say: a post
  recorded that a moderator deleted, which the bot leaves be, and
  duplicates of the post Discord refused to delete, which the next run
  for the event deletes.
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

      {:ok, {:duplicates_left, left}} ->
        duplicates =
          Enum.map_join(left, ", ", fn {post_id, reason} -> "#{post_id} (#{inspect(reason)})" end)

        Logger.warning(
          "The forum keeps duplicates of the post of event #{event_id} that Discord refused " <>
            "to delete: #{duplicates}. The next run for the event deletes them."
        )

        :ok

      {:ok, _outcome} ->
        :ok

      {:error, _failure} = failed ->
        failed
    end
  end

  @doc "Why a run failed, in words for the log, saying what fixes it where something does."
  @spec describe(DrawEventPost.failure()) :: String.t()
  def describe({:tag_missing, name}),
    do:
      "the forum has no #{name} tag (a server admin renamed or deleted it): run /setup " <>
        "again, which puts the tags back"

  def describe({:no_status_tag, status}),
    do: "the event has no post yet and its status, #{status}, has no tag to create one with"

  def describe({step, reason}) when step in [:read_event, :record_post],
    do: "the server failed at #{step}: #{inspect(reason)}"

  def describe({step, reason}), do: "Discord refused at #{step}: #{inspect(reason)}"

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
