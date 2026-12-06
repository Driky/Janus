defmodule Server.EventPlanning.Domain.ForumPostReference do
  @moduledoc """
  Where a published event is posted in Discord: the forum channel, fixed
  when the event is published, and the ID of its forum post, nil until the
  bot records the post it created there. A draft has none.

  The forum channel is the one its Discord server had when the event was
  published: a later `/setup` that replaces the Discord server's forum
  channel does not move an event already published, and the bot creates
  its post in the forum fixed here.
  """

  alias Server.EventPlanning.Domain.ChannelId

  @enforce_keys [:forum_channel_id, :post_id]
  defstruct [:forum_channel_id, :post_id]

  @type t :: %__MODULE__{forum_channel_id: ChannelId.t(), post_id: ChannelId.t() | nil}

  @doc "A reference to a post not created yet, in the forum channel given."
  @spec in_forum(ChannelId.t()) :: t()
  def in_forum(%ChannelId{} = forum_channel_id),
    do: %__MODULE__{forum_channel_id: forum_channel_id, post_id: nil}

  @doc """
  The reference with the post `post_id` recorded in it. The first post
  recorded stays: recording it again changes nothing, and another post is
  refused (`:another_post_recorded`).
  """
  @spec record_post(t(), ChannelId.t()) :: {:ok, t()} | {:error, :another_post_recorded}
  def record_post(%__MODULE__{post_id: nil} = reference, %ChannelId{} = post_id),
    do: {:ok, %{reference | post_id: post_id}}

  # A retry of the record that won: nothing changes.
  def record_post(%__MODULE__{post_id: post_id} = reference, %ChannelId{} = post_id),
    do: {:ok, reference}

  def record_post(%__MODULE__{}, %ChannelId{}), do: {:error, :another_post_recorded}
end
