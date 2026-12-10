defmodule Bot.Discord.Application.UpdateStatusCard do
  @moduledoc """
  Updates the status card of an event's post after a change to its
  roster, with one Discord request: it reads the event as a reader acting
  for no Person and edits the card of the post recorded in place. An
  event it does not see (a draft, or gone) has no card: nothing to do.
  An event with no post recorded (the run that should have drawn it
  failed, or was killed before recording it) has its whole post drawn by
  `Bot.Discord.Application.DrawEventPost`, which finds the post or
  creates it, as it would be without this update.

  A change to the roster changes only the counts the card shows: the
  post's title follows the event's title and its tag the event's status,
  and duplicates of the post arise only where one is created, which only
  the drawing of the whole post (`Bot.Discord.Application.DrawEventPost`)
  does. So it neither reads the post nor the forum, nor sweeps it.

  A post Discord closed for quiet is not read first to find it closed:
  Discord refuses the edit of a message in a closed post (`:post_closed`),
  and on that refusal the post is reopened, its lock left as a moderator
  set it, and the card edited once more, two more requests. No status
  wants its post closed yet; Done and Cancelled, which close it, will
  change this.

  A post or status card a moderator deleted is left as it is and
  reported: the reference is first writer wins, so no other post can be
  recorded (replacing a deleted event post is a later decision). Any
  other step the server or Discord refuses ends the update with the step it
  stopped at, and why.
  """

  alias Bot.Discord.Application.DrawEventPost
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.StatusCard

  @doc "Updates the status card of the event `event_id` with `ports`."
  @spec run(DrawEventPost.ports(), String.t()) ::
          {:ok, DrawEventPost.outcome()} | {:error, DrawEventPost.failure()}
  def run(%{server: server} = ports, event_id) do
    case server.get_event(event_id, nil) do
      {:ok, %Event{forum_post: %EventForumPost{post_id: nil}}} ->
        DrawEventPost.run(ports, event_id)

      {:ok, %Event{} = event} ->
        edit(ports, event)

      {:error, :not_found} ->
        {:ok, :not_published}

      {:error, reason} ->
        {:error, {:read_event, reason}}
    end
  end

  defp edit(%{posts: posts}, %Event{forum_post: %{post_id: post_id}} = event) do
    message = %{embed: StatusCard.card(event)}

    case posts.edit_first_message(post_id, message) do
      # Discord closes a post that goes quiet, and refuses to edit a
      # message in it: reopened, its lock left as a moderator set it, then
      # edited once more. No status wants its post closed yet; Done and
      # Cancelled will, and change this.
      {:error, :post_closed} ->
        case posts.reopen_closed_post(post_id) do
          :ok -> edited(post_id, posts.edit_first_message(post_id, message))
          {:error, reason} -> {:error, {:reopen_post, reason}}
        end

      answer ->
        edited(post_id, answer)
    end
  end

  defp edited(_post_id, :ok), do: {:ok, :drawn}

  # A moderator deleted the post, or its status card, which can never be
  # edited again: the post is left as it is.
  defp edited(post_id, {:error, refusal}) when refusal in [:unknown_channel, :unknown_message],
    do: {:ok, {:post_gone, post_id}}

  defp edited(_post_id, {:error, reason}), do: {:error, {:edit_status_card, reason}}
end
