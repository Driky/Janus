defmodule Bot.Discord.Domain.StartHere do
  @moduledoc """
  The Start here post the bot pins in the server's forum: its title, its
  message and the two buttons under it, New event and My to-do list.
  """

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.Forum
  alias Bot.Discord.Domain.ForumLock
  alias Bot.Discord.Domain.ForumPost

  @typedoc "A button under the post's message: its label and the ID it carries."
  @type button :: %{label: String.t(), button_id: ButtonId.t()}

  @typedoc "The post's first message: its text and its buttons."
  @type message :: %{content: String.t(), buttons: [button(), ...]}

  @typedoc """
  What to do with the forum's posts so it holds exactly one Start here
  post of the bot's, pinned: the post to keep, or nil to create one, the
  posts to delete, and the pinned posts to unpin.
  """
  @type reconciliation :: %{
          keep: ForumPost.t() | nil,
          delete: [ForumPost.t()],
          unpin: [ForumPost.t()]
        }

  # Never renamed: the posts already pinned carry them (see the README's
  # "Buttons"), and the later stories route exactly these.
  @new_event "new_event"
  @my_to_do_list "my_to_do_list"

  # The post's title, which is also the name of the tag it carries (see
  # `Bot.Discord.Domain.ForumLock`).
  @title "Start here"

  @content "Plan an event with the people in this server. New event starts one; My to-do " <>
             "list shows what is waiting on you: votes, answers, tasks and payments. Only " <>
             "you see what these buttons open."

  @doc """
  The action of the New event button. Never renamed: the posts already
  pinned carry it.
  """
  @spec new_event_action() :: String.t()
  def new_event_action, do: @new_event

  @doc """
  The action of the My to-do list button. Never renamed: the posts already
  pinned carry it.
  """
  @spec my_to_do_list_action() :: String.t()
  def my_to_do_list_action, do: @my_to_do_list

  @doc "The post's title."
  @spec title() :: String.t()
  def title, do: @title

  @doc "The post's first message, with its New event and My to-do list buttons."
  @spec message() :: message()
  def message do
    %{
      content: @content,
      buttons: [button("New event", @new_event), button("My to-do list", @my_to_do_list)]
    }
  end

  defp button(label, action) do
    {:ok, button_id} = ButtonId.new(action)
    %{label: label, button_id: button_id}
  end

  @doc """
  Works out, from the posts found in the forum, the bot's user ID and the
  ID of the Start here tag, which post to keep, which to delete and which
  to unpin.

  The bot's posts are those it owns that carry the Start here tag. It
  keeps the pinned one among them, else the oldest, else none, so one is
  created, and deletes every other one, so a rerun of `/setup` leaves one.
  Two setups of one forum at the same moment can each create a post, since
  each lists the forum before the other creates; the next `/setup` deletes
  the extra one. A forum pins one post, and Discord refuses to pin a
  second, so every pinned post but the one kept is unpinned. Discord
  clears the pin when a post is closed (archived), as measured, so a
  closed post never counts as pinned here, and the flags `posts` were read
  with, before any is reopened, are the ones to go by. A post the bot does
  not own is never deleted, only unpinned. Posts are told apart by ID, so
  two copies of one post, read at different moments, are one post: no
  copy of the kept one is deleted or unpinned.
  """
  @spec reconcile([ForumPost.t()], String.t(), String.t()) :: reconciliation()
  def reconcile(posts, bot_user_id, start_here_tag_id) do
    ours = Enum.filter(posts, &ours?(&1, bot_user_id, start_here_tag_id))
    keep = kept(ours)
    # Compared by ID: a post handed over twice, as copies read at different
    # moments, is one post, so no copy of the kept one is deleted or unpinned.
    kept_id = keep && keep.id
    unpin = Enum.filter(posts, &(ForumPost.pinned?(&1) and &1.id != kept_id))

    %{keep: keep, delete: Enum.reject(ours, &(&1.id == kept_id)), unpin: unpin}
  end

  # The pinned one, which members already see on top, else the oldest: a
  # snowflake grows with time, compared as a number since one with more
  # digits is newer even when it sorts first as text.
  defp kept([]), do: nil

  defp kept(ours) do
    oldest = Enum.min_by(ours, &String.to_integer(&1.id))
    Enum.find(ours, oldest, &ForumPost.pinned?/1)
  end

  # The bot's Start here post is one it created, carrying the Start here
  # tag: the bot holds no state, so that is how it finds it again.
  defp ours?(%ForumPost{} = post, bot_user_id, start_here_tag_id),
    do: post.owner_id == bot_user_id and start_here_tag_id in post.applied_tag_ids

  @doc """
  The ID of the forum's Start here tag, found by the exact name the lock
  gives it (see `Bot.Discord.Domain.ForumLock`), or `:no_start_here_tag`
  when a Discord server admin renamed or deleted it since.
  """
  @spec tag_id(Forum.t()) :: {:ok, String.t()} | {:error, :no_start_here_tag}
  def tag_id(%Forum{available_tags: tags}) do
    tag_name = ForumLock.start_here_tag()

    case Enum.find(tags, &(&1.name == tag_name)) do
      nil -> {:error, :no_start_here_tag}
      tag -> {:ok, tag.id}
    end
  end
end
