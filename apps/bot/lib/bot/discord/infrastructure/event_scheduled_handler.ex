defmodule Bot.Discord.Infrastructure.EventScheduledHandler do
  @moduledoc """
  The handler of `EventScheduled`: an organizer set the date of an event,
  so the bot draws its post and asks everyone Interested to confirm
  (`Bot.Discord.Application.AskToConfirm`, run by
  `Bot.Discord.Infrastructure.EventPosts`).
  """

  @behaviour Bot.Discord.Infrastructure.DomainEventHandler

  alias Bot.Discord.Infrastructure.EventPosts
  alias Janus.Client.EventScheduled

  require Logger

  @impl true
  def critical?, do: true

  @impl true
  def handle_event(%EventScheduled{data: %{event_id: event_id, schedule: schedule}} = scheduled) do
    request = %{
      event_id: event_id,
      event_version: scheduled.event_version,
      occurred_at: scheduled.occurred_at,
      schedule: %{
        starts_at: schedule.starts_at,
        time_zone: schedule.time_zone,
        duration_minutes: schedule.duration_minutes
      }
    }

    case EventPosts.ask_to_confirm(request) do
      {:ok, outcome} ->
        log_outcome(request, outcome)

      {:error, failure} = failed ->
        Logger.error(
          "Asking those Interested in event #{event_id} to confirm its date failed: " <>
            "#{EventPosts.describe(failure)}. The event is frozen until it succeeds; " <>
            "meanwhile the organizer's Refresh on the setup card draws its post."
        )

        failed
    end
  end

  def handle_event(_domain_event), do: :ok

  # The run cannot tell whom it asked: it asked nobody rather than mention
  # people twice, and only the log says the request may be missing.
  defp log_outcome(request, :lookup_cut) do
    Logger.warning(
      "Asked nobody in event #{request.event_id} to confirm its date (Event version " <>
        "#{request.event_version}): the first 500 messages posted in its post since the date " <>
        "was set hold no end of them, so the bot cannot tell whom its request already asked, " <>
        "and asks nobody rather than mention people twice."
    )
  end

  # Nobody can be asked in a post a moderator deleted, now or on a retry,
  # so the Event is not frozen over it.
  defp log_outcome(request, {:post_gone, post_id}) do
    Logger.warning(
      "Asked nobody in event #{request.event_id} to confirm its date: its forum post " <>
        "#{post_id} is gone from Discord (a moderator deleted it or its status card), and no " <>
        "other post can be recorded for the event."
    )
  end

  defp log_outcome(_request, {:asked, _count}), do: :ok

  # Nothing to ask is no failure: the Event is not frozen over it.
  defp log_outcome(request, nothing_to_ask) do
    Logger.info(
      "Asked nobody in event #{request.event_id} to confirm its date: " <>
        "#{why_nobody(nothing_to_ask)}."
    )
  end

  defp why_nobody(:nobody_to_ask), do: "nobody Interested has a Discord account"
  defp why_nobody(:asked_already), do: "its request asked everyone Interested already"
  defp why_nobody(:date_moved), do: "the event's date moved since, and its change asks for itself"

  defp why_nobody({:not_scheduled, status}),
    do: "the event is " <> String.replace(status, "_", " ")
end
