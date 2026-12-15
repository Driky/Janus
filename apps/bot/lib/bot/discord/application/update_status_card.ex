defmodule Bot.Discord.Application.UpdateStatusCard do
  @moduledoc """
  Updates the status card of an event's post after a change to its counts,
  its date poll's tally or its place, with one Discord request: it reads the
  event as a reader acting for no Person, edits the status card of the post
  recorded in place, and reads the event again, a second server call, which
  is no Discord request.

  A change to the roster, or a decline, changes only the counts and the
  tally the card shows, a ballot only the tally, and a change to the place
  only its Where field: the post's title
  follows the event's title and its tag the event's status, and
  duplicates of the post arise only where one is created, which only the
  drawing of the whole post (`Bot.Discord.Application.DrawEventPost`)
  does. So it reads neither the post nor the forum, and sweeps nothing.

  1. An event it does not see (a draft, whose place its organizers may
     set, or gone) has no card: nothing to do.
  2. An event with no post recorded (the run that should have drawn it
     failed, or was killed before recording it) has its whole post drawn
     by `DrawEventPost`, which finds the post or creates it, as it would
     be without this update, after a change to the roster or a ballot
     (`:draw`). After a change to the place (`:leave`), it is left to
     publishing's handler instead (`:no_post_recorded`): a draft's place is
     set before its publishing, so a bot behind on the stream reads that
     change once the event is published and before it handles its
     `EventPublished`, and drawing the post then would race publishing's run
     to create it.
  3. An event whose post ends closed for good
     (`Bot.Discord.Domain.Event.post_closed_for_good?/1`: cancelled, or
     done) has its whole post drawn by `DrawEventPost` too, which reopens
     the post when closed, redraws it, then closes and locks it again: the
     card edit alone would leave its post reopened, open to members, when
     the change is handled after the cancel or the archiving (its handler
     ran last, or the stream was replayed). Drawing the whole post costs a
     few more requests, and sweeps, on an event that takes no more
     interest, so is rare.
  4. With a post recorded, the card is edited. A post Discord closed for
     quiet is not read first to find it closed: Discord refuses the edit
     of a message in a closed post (`:post_closed`), and on that refusal
     the post is reopened, its lock left as a moderator set it, and the
     card edited once more, two more requests; a second refusal fails the
     update rather than reopen the post again. The event may have moved on
     since the update read it, and its edit have landed after the run that
     drew the change edited the card. After a cancel or an archiving, the
     post it reopened may be the one that run closed and locked, or its
     edit have landed before that run closed the post, leaving the old
     status under the Cancelled or Done tag. After a date set, or a date
     poll closed or replaced, the card would go on showing what is over,
     such as a Vote button, and no later domain event is sure to redraw
     it. So, whatever the edit answered, reopened or not, it reads the
     event again, and hands one whose status or current date poll changed
     since (`Bot.Discord.Domain.Event.same_state?/2`) to `DrawEventPost`,
     which redraws its whole post as it now is, and closes and locks a
     cancelled or done event's. Each change is stored before its run edits
     the card, so an update whose edit landed after that one reads the
     event as it now is; their run that comes after the update's edits
     draws the post itself. A read that fails fails the update, which runs
     again when the failure may pass. A post or status card a moderator
     deleted, found by the edit or by the reopen, is left as it is and
     reported: the reference is first writer wins, so no other post can be
     recorded (replacing a deleted event post is a later decision).

  Any other step the server or Discord refuses ends the update with the
  step it stopped at, and why. An update stopped by a failure that may
  pass is run again once, whole, as a drawing of the post is, the retry
  started only with an attempt's time left before the deadline (see
  `Bot.Discord.Application.Retry`): every step is idempotent. The first
  attempt starts whatever time is left, since a kill at the deadline
  leaves nothing half done: the update creates nothing. The drawing it
  hands an event with no post recorded keeps its own rules.
  """

  alias Bot.Discord.Application.DrawEventPost
  alias Bot.Discord.Application.Retry
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.StatusCard

  @typedoc """
  What the update does for an event with no post recorded: draws its
  whole post (`:draw`), as after a change to the roster, or leaves it to
  publishing's handler, which draws it (`:leave`), as after a change to
  the place.
  """
  @type missing_post :: :draw | :leave

  @typedoc """
  How an update ended: as a drawing of the post does, or with no post
  recorded, left to publishing (`:no_post_recorded`).
  """
  @type outcome :: DrawEventPost.outcome() | :no_post_recorded

  @doc """
  Updates the status card of the event `event_id` with `ports`, doing
  what `missing_post` says for an event with no post recorded.
  """
  @spec run(DrawEventPost.ports(), String.t(), missing_post()) ::
          {:ok, outcome()} | {:error, DrawEventPost.failure()}
  def run(ports, event_id, missing_post) do
    attempt = fn -> attempt(ports, event_id, missing_post) end

    case Retry.once(ports, attempt.(), attempt) do
      :whole_post -> DrawEventPost.run(ports, event_id)
      result -> result
    end
  end

  defp attempt(%{server: server} = ports, event_id, missing_post) do
    case server.get_event(event_id, nil) do
      {:ok, %Event{forum_post: %EventForumPost{post_id: nil}}} -> missing(missing_post)
      {:ok, %Event{} = event} -> edit_or_draw(ports, event)
      {:error, :not_found} -> {:ok, :not_published}
      {:error, reason} -> {:error, {:read_event, reason}}
    end
  end

  # An event whose post ends closed for good (cancelled or done) has its
  # whole post drawn, which closes and locks it again once redrawn.
  defp edit_or_draw(ports, event) do
    if Event.post_closed_for_good?(event), do: :whole_post, else: edit(ports, event)
  end

  defp missing(:draw), do: :whole_post
  defp missing(:leave), do: {:ok, :no_post_recorded}

  defp edit(%{posts: posts} = ports, %Event{forum_post: %{post_id: post_id}} = event) do
    message = %{embed: StatusCard.card(event)}

    case posts.edit_first_message(post_id, message) do
      # Discord closes a post that goes quiet, and refuses to edit a
      # message in it: reopened, its lock left as a moderator set it, then
      # edited once more. A cancelled or done event's post, closed for
      # good, never gets here when the update read it so: its whole post
      # is drawn instead.
      {:error, :post_closed} ->
        case posts.reopen_closed_post(post_id) do
          :ok ->
            read_again(ports, event, edited(post_id, posts.edit_first_message(post_id, message)))

          # A moderator deleted it since the refused edit.
          {:error, :unknown_channel} ->
            {:ok, {:post_gone, post_id}}

          {:error, reason} ->
            {:error, {:reopen_post, reason}}
        end

      answer ->
        read_again(ports, event, edited(post_id, answer))
    end
  end

  # The event may have moved on since the update read it, and the edit have
  # landed after the run that drew the change edited the card: a cancel or
  # an archiving, whose run had closed and locked the post the update
  # reopened, or was about to; a date set; a date poll closed, whose card
  # would go on asking for votes with no later domain event sure to redraw
  # it. So, whatever the edit answered, the event is read again, and one
  # whose status or date poll changed since has its whole post drawn, as it
  # now is, which closes and locks a cancelled or done event's. Each change
  # is stored before its run edits the card, so an update whose edit landed
  # after that one reads the event as it now is. Their run that comes after
  # the update's edits draws the post itself. A read that fails fails the
  # update, which runs again when the failure may pass.
  defp read_again(%{server: server}, %Event{event_id: event_id} = event, edited) do
    case server.get_event(event_id, nil) do
      {:ok, %Event{} = current} ->
        if Event.same_state?(event, current), do: edited, else: :whole_post

      {:error, reason} ->
        {:error, {:read_event, reason}}
    end
  end

  defp edited(_post_id, :ok), do: {:ok, :drawn}

  # A moderator deleted the post, or its status card, which can never be
  # edited again: the post is left as it is.
  defp edited(post_id, {:error, refusal}) when refusal in [:unknown_channel, :unknown_message],
    do: {:ok, {:post_gone, post_id}}

  defp edited(_post_id, {:error, reason}), do: {:error, {:edit_status_card, reason}}
end
