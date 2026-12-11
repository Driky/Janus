defmodule Bot.Discord.Infrastructure.ParticipantWithdrewHandler do
  @moduledoc """
  The handler of `ParticipantWithdrew`: a participant withdrew from an
  event, so the bot tells its organizers by a notice posted in the
  event's forum post that mentions them
  (`Bot.Discord.Application.NotifyWithdrawal`, run by
  `Bot.Discord.Infrastructure.EventPosts`), the notice marked with the
  domain event's envelope ID. Every other domain event is left alone; the
  `RosterChanged` recorded after it has the status card redrawn by its
  own handler.

  **Critical.** The notice is a one-time message that no later domain
  event of the Event repeats: no redraw of the status card tells the
  organizers someone withdrew, so skipping a failed notice loses it for
  good. So a failure freezes the Event (see
  `Bot.Discord.Infrastructure.DomainEventHandler`), holding back its later
  domain events until the server's retry posts it. Because of that, the
  handler fails only when the notice could still be posted on a retry: a
  read the notice needs or a post or reopen refused, a post not yet
  recorded that cannot be drawn, too little time left, or a post this
  run posted in on an event cancelled since that it could not close
  again. Everything else succeeds: nothing to tell (an event a reader
  acting for no Person does not see, a cancelled event, whose post is
  closed and locked, an event that took place, is settling up or done,
  no Person under the PersonId, or a participant no longer Withdrawn,
  who came back since), or no organizer left to mention, is logged at
  info; an organizer with no Discord account, whom only email, not built
  yet, would reach, is logged at info by PersonId; a post a moderator
  deleted, in which nobody can read a notice, now or on a retry, is
  logged as a warning naming the event and the post; a duplicate notice
  Discord refused to delete, or left for want of time, is logged as a
  warning naming the post and the message, and a sweep for duplicates
  that stopped as a warning that duplicates may remain, or at info when
  the run found the notice posted already and so posted none, through
  `Bot.Discord.Infrastructure.EventPosts`, since the notice is posted;
  and a cancelled event's post that an earlier run left open and this
  run could not read or close is logged as a warning, since closing it
  is the `EventCancelled` handler's job. Every line names Persons by PersonId
  alone. Each drawing of the post the notice runs is logged as any
  drawing is, through `Bot.Discord.Infrastructure.EventPosts`.

  It is safe to replay as a whole domain event: the notice looks in the
  post for the bot's notice of this envelope ID before it posts, so a
  second delivery, a replay or a retry, each after the first run, posts
  nothing more. That marker deduplicates runs one after another: two
  bots of an overlapping deploy may both post, and the sweep after
  posting then leaves one notice, the oldest, though both may have
  notified the organizers once each before it (a mention's notification
  may outlive the deleted message).
  """

  @behaviour Bot.Discord.Infrastructure.DomainEventHandler

  alias Bot.Discord.Infrastructure.EventPosts
  alias Janus.Client.ParticipantWithdrew

  require Logger

  @impl true
  def critical?, do: true

  @impl true
  def handle_event(%ParticipantWithdrew{
        id: envelope_id,
        data: %{event_id: event_id, person_id: person_id}
      }) do
    case EventPosts.notify_withdrawal(envelope_id, event_id, person_id) do
      {:ok, outcome} ->
        log_outcome(event_id, person_id, outcome)

      {:error, failure} = failed ->
        Logger.error(
          "Telling the organizers of event #{event_id} that Person #{person_id} withdrew " <>
            "failed: #{EventPosts.describe_notify(failure)}. The event is frozen until it " <>
            "succeeds."
        )

        failed
    end
  end

  def handle_event(_domain_event), do: :ok

  # The organizers are told; those with no Discord account (web-only
  # Persons) cannot be, until email exists. The lines name Persons by
  # PersonId alone, never by their names.
  defp log_outcome(event_id, person_id, {told, unmentionable})
       when told in [:posted, :already_posted] do
    Enum.each(unmentionable, &log_unmentionable(event_id, person_id, &1))
  end

  defp log_outcome(event_id, person_id, {:nobody_to_mention, unmentionable}) do
    Enum.each(unmentionable, &log_unmentionable(event_id, person_id, &1))

    Logger.info(
      "Nobody is told that Person #{person_id} withdrew from event #{event_id}: no organizer " <>
        "is left to mention."
    )
  end

  # Nobody can read a notice in a post a moderator deleted, now or on a
  # retry, so the event is not frozen over it.
  defp log_outcome(event_id, person_id, {:post_gone, post_id}) do
    Logger.warning(
      "Nobody is told that Person #{person_id} withdrew from event #{event_id}: its forum " <>
        "post #{post_id} is gone from Discord (a moderator deleted it), and no other post " <>
        "can be recorded for the event."
    )
  end

  # Closing a cancelled or done event's post is the EventCancelled or
  # EventArchived handler's job: the notice, which did not reopen it, logs
  # and moves on.
  defp log_outcome(event_id, _person_id, {:cancelled_post_not_closed, post_id, failure}) do
    Logger.warning(
      "Event #{event_id} is cancelled or done, and its forum post #{post_id} may be left " <>
        "open: #{EventPosts.describe(failure)}. The organizer's Refresh on the setup card " <>
        "draws it again, which closes and locks it."
    )
  end

  defp log_outcome(event_id, person_id, nothing_to_tell) do
    Logger.info(
      "Nobody is told that Person #{person_id} withdrew from event #{event_id}: " <>
        "#{why_nothing(nothing_to_tell)}."
    )
  end

  defp log_unmentionable(event_id, person_id, organizer_id) do
    Logger.info(
      "Organizer #{organizer_id} of event #{event_id} is not told that Person #{person_id} " <>
        "withdrew: they have no Discord account to mention, and email is not built yet."
    )
  end

  defp why_nothing(:not_published), do: "the event is not published, or gone"
  defp why_nothing(:cancelled), do: "the event is cancelled, its post closed"

  defp why_nothing(:no_longer_open),
    do: "the event takes no more withdrawals, as it took place, is settling up or done"

  defp why_nothing(:no_person), do: "no Person has the PersonId any more"

  defp why_nothing(:not_withdrawn),
    do: "the Person is no longer Withdrawn, having come back since"
end
