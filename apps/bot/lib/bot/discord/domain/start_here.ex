defmodule Bot.Discord.Domain.StartHere do
  @moduledoc """
  The Start here post the bot pins in the server's forum: its title, its
  message and the two buttons under it, New event and My to-do list.
  """

  alias Bot.Discord.Domain.ButtonId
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
  """
  @spec reconcile([ForumPost.t()], String.t(), String.t()) :: reconciliation()
  def reconcile(posts, bot_user_id, start_here_tag_id) do
    case Enum.filter(posts, &ours?(&1, bot_user_id, start_here_tag_id)) do
      [] ->
        %{keep: nil, delete: [], unpin: []}

      ours ->
        oldest = Enum.min_by(ours, &String.to_integer(&1.id))
        keep = Enum.find(ours, oldest, &ForumPost.pinned?/1)
        %{keep: keep, delete: List.delete(ours, keep), unpin: []}
    end
  end

  # The bot's Start here post is one it created, carrying the Start here
  # tag: the bot holds no state, so that is how it finds it again.
  defp ours?(%ForumPost{} = post, bot_user_id, start_here_tag_id),
    do: post.owner_id == bot_user_id and start_here_tag_id in post.applied_tag_ids
end
