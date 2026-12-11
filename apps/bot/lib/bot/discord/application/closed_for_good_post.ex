defmodule Bot.Discord.Application.ClosedForGoodPost do
  @moduledoc """
  The check a run that writes nothing on a cancelled or done event makes
  of its post, which must stay closed and locked
  (`Bot.Discord.Domain.Event.post_closed_for_good?/1`): an earlier run of
  it may have reopened the post to write in it and stopped before it
  could close it again. Shared by `Bot.Discord.Application.FollowEventPost`
  and `Bot.Discord.Application.NotifyWithdrawal`, whose callers draw the
  whole post of one found open, which closes and locks it.
  """

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.ForumPost

  @doc """
  What `posts` (a `Bot.Discord.Application.ForumPosts`) say of the post of
  `event`, cancelled or done, with `nothing` the outcome that says why the
  run writes nothing: `{:ok, nothing}` for an event with no post
  recorded, a post closed and locked, or one a moderator deleted;
  `{:close_for_good, post_id, nothing}` for one found open, for the caller
  to draw; and, for a read Discord refused, `{:ok,
  {:cancelled_post_not_closed, post_id, {:read_post, reason}}}`: the run
  did not reopen that post, and closing a cancelled or done event's post
  is its own handler's job, so the run does not hold the event back over
  it, and reports it.
  """
  @spec check(module(), Event.t(), outcome) ::
          {:ok, outcome | {:cancelled_post_not_closed, String.t(), {:read_post, term()}}}
          | {:close_for_good, String.t(), outcome}
        when outcome: term()
  def check(_posts, %Event{forum_post: %EventForumPost{post_id: nil}}, nothing),
    do: {:ok, nothing}

  def check(posts, %Event{forum_post: %EventForumPost{post_id: post_id}}, nothing) do
    case posts.fetch_post(post_id) do
      {:ok, %ForumPost{archived?: true, locked?: true}} -> {:ok, nothing}
      {:ok, %ForumPost{}} -> {:close_for_good, post_id, nothing}
      {:error, :unknown_channel} -> {:ok, nothing}
      {:error, reason} -> {:ok, {:cancelled_post_not_closed, post_id, {:read_post, reason}}}
    end
  end
end
