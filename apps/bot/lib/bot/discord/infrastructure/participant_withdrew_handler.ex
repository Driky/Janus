defmodule Bot.Discord.Infrastructure.ParticipantWithdrewHandler do
  @moduledoc """
  The handler of `ParticipantWithdrew`: a participant withdrew from an
  event, so the bot tells its organizers by a notice posted in the
  event's forum post that mentions them
  (`Bot.Discord.Application.NotifyWithdrawal`, run by
  `Bot.Discord.Infrastructure.EventPosts`).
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
