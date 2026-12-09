defmodule Server.DomainEvents.Announcer do
  @moduledoc """
  Wakes the readers of `Server.DomainEvents.Feed` once a command has
  committed new domain events, and owns where that wake-up travels: the
  PubSub and its topic, spelt nowhere else.

  It stays inside the `Server.DomainEvents` boundary, which does not export
  it: only `Server.DomainEvents.transact/2` announces a commit, and the web
  layer, which sees `Feed` alone, can subscribe to the wake-up but never
  send one.
  """

  alias Server.DomainEvents.Feed

  @pubsub Server.PubSub
  @topic "domain_events:appended"

  @doc """
  Wakes the subscribers with `t:Server.DomainEvents.Feed.wake_up/0`. It
  returns what `Phoenix.PubSub.broadcast/3` returns, and may raise or exit
  when the PubSub is down; the caller contains that, since the command has
  committed.

  Options:

    * `:pubsub`: the `Phoenix.PubSub` to wake subscribers on. Defaults to
      `Server.PubSub`.
  """
  @spec announce(keyword()) :: :ok | {:error, term()}
  def announce(opts \\ []) do
    Phoenix.PubSub.broadcast(pubsub(opts), @topic, {Feed, :appended})
  end

  @doc """
  Subscribes the calling process to the wake-up `announce/1` sends, for
  `Server.DomainEvents.Feed.subscribe/1`. Takes the same options.
  """
  @spec subscribe(keyword()) :: :ok
  def subscribe(opts \\ []) do
    :ok = Phoenix.PubSub.subscribe(pubsub(opts), @topic)
  end

  defp pubsub(opts), do: Keyword.get(opts, :pubsub, @pubsub)
end
