defmodule Bot.Discord.Application.ForumPosts do
  @moduledoc """
  The port through which the use cases find and write the posts of a
  Discord forum, such as its pinned Start here post. The infrastructure
  layer implements it over Discord's REST API. Each call returns, on
  failure, why Discord refused it (see
  `Bot.Discord.Domain.ForumSetup.refusal/0`).
  """

  alias Bot.Discord.Domain.Following
  alias Bot.Discord.Domain.ForumPost
  alias Bot.Discord.Domain.ForumSetup
  alias Bot.Discord.Domain.MentionReply
  alias Bot.Discord.Domain.PostMessage
  alias Bot.Discord.Domain.StartHere
  alias Bot.Discord.Domain.StatusCard

  @typedoc """
  A post's first message: the Start here post's text and buttons, or an
  event post's status card, an embed with its buttons.
  """
  @type message :: StartHere.message() | %{embed: StatusCard.t()}

  @doc "The forum's open (active) posts, in the guild given."
  @callback list_open_posts(guild_id :: String.t(), forum_id :: String.t()) ::
              {:ok, [ForumPost.t()]} | {:error, ForumSetup.refusal()}

  @doc "The post with the ID given."
  @callback fetch_post(post_id :: String.t()) ::
              {:ok, ForumPost.t()} | {:error, ForumSetup.refusal()}

  @typedoc """
  What the bot reads of a post's first message: the footer text of its
  embed, where a status card carries its post marker, or nil for a
  message with none.
  """
  @type first_message :: %{footer: String.t() | nil}

  @doc "The first message of the post, which has the post's ID."
  @callback fetch_first_message(post_id :: String.t()) ::
              {:ok, first_message()} | {:error, ForumSetup.refusal()}

  @doc "Every one of the forum's closed (archived) posts."
  @callback list_closed_posts(forum_id :: String.t()) ::
              {:ok, [ForumPost.t()]} | {:error, ForumSetup.refusal()}

  @doc """
  The forum's most recently closed (archived) posts: the first page only,
  newest first, at most 100.
  """
  @callback list_recent_closed_posts(forum_id :: String.t()) ::
              {:ok, [ForumPost.t()]} | {:error, ForumSetup.refusal()}

  @doc """
  Creates a post in the forum with the title, the tags and the first
  message given, and returns its ID.
  """
  @callback create_post(
              forum_id :: String.t(),
              title :: String.t(),
              tag_ids :: [String.t()],
              message()
            ) :: {:ok, post_id :: String.t()} | {:error, ForumSetup.refusal()}

  @doc "Deletes the post, with its messages."
  @callback delete_post(post_id :: String.t()) :: :ok | {:error, ForumSetup.refusal()}

  @doc "Reopens a closed or locked post."
  @callback reopen_post(post_id :: String.t()) :: :ok | {:error, ForumSetup.refusal()}

  @doc """
  Reopens a closed post and leaves its lock as it is, so a lock a
  moderator put on it stays.
  """
  @callback reopen_closed_post(post_id :: String.t()) :: :ok | {:error, ForumSetup.refusal()}

  @doc """
  Closes and locks the post, so that only moderators can write in it or
  reopen it, as a cancelled or done event's post is. Discord refuses to edit a
  closed post, so everything else is written first.
  """
  @callback close_and_lock_post(post_id :: String.t()) :: :ok | {:error, ForumSetup.refusal()}

  @doc "Replaces the post's title and tags."
  @callback edit_post(post_id :: String.t(), title :: String.t(), tag_ids :: [String.t()]) ::
              :ok | {:error, ForumSetup.refusal()}

  @doc """
  Replaces the text and buttons, or the embed and buttons, of the post's
  first message, or answers `:unknown_message` when a moderator deleted
  that message and kept the post.
  """
  @callback edit_first_message(post_id :: String.t(), message()) ::
              :ok | {:error, ForumSetup.refusal()}

  @doc """
  Replaces the text of the post's first message alone (see
  `t:Bot.Discord.Domain.Following.text/0`), leaving its embed and buttons
  as they are, so it never undoes a redraw of the status card that ran
  meanwhile; answers as `c:edit_first_message/2` does.
  """
  @callback edit_first_message_text(post_id :: String.t(), Following.text()) ::
              :ok | {:error, ForumSetup.refusal()}

  @doc "Replaces the post's channel flags, which say whether it is pinned."
  @callback set_post_flags(post_id :: String.t(), flags :: non_neg_integer()) ::
              :ok | {:error, ForumSetup.refusal()}

  @doc """
  Whether the Discord user `user_id` is a member of the post's thread, so
  follows it: `:member`, or `:not_member`.
  """
  @callback member_of_post(post_id :: String.t(), user_id :: String.t()) ::
              {:ok, :member | :not_member} | {:error, ForumSetup.refusal()}

  @doc """
  Posts a message of a reply that mentions people, such as a confirm
  request, in the post, resolving the mentions it lists alone (see
  `Bot.Discord.Domain.MentionReply`).
  """
  @callback post_message(post_id :: String.t(), MentionReply.message()) ::
              :ok | {:error, ForumSetup.refusal()}

  @doc """
  A page of the post's messages posted after the message `after_id`: the
  at most 100 posted right after it, in no particular order, each telling
  whether the bot itself posted it. Answers `:bot_user_unknown` while the
  bot does not know its own user yet (before Discord's READY), which a
  moment later may not meet.
  """
  @callback read_messages_after(post_id :: String.t(), after_id :: String.t()) ::
              {:ok, [PostMessage.t()]} | {:error, ForumSetup.refusal() | :bot_user_unknown}
end
