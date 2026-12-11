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

  @impl true
  def critical?, do: true

  @impl true
  def handle_event(%EventScheduled{data: %{event_id: event_id, schedule: schedule}} = scheduled) do
    {:ok, _outcome} =
      EventPosts.ask_to_confirm(%{
        event_id: event_id,
        event_version: scheduled.event_version,
        occurred_at: scheduled.occurred_at,
        schedule: %{
          starts_at: schedule.starts_at,
          time_zone: schedule.time_zone,
          duration_minutes: schedule.duration_minutes
        }
      })

    :ok
  end

  def handle_event(_domain_event), do: :ok
end
