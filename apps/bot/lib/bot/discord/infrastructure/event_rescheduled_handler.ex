defmodule Bot.Discord.Infrastructure.EventRescheduledHandler do
  @moduledoc """
  The handler of `EventRescheduled`: an organizer moved the date of a
  scheduled event, which turned everyone Going back to Interested, since
  their confirmation was for the old date. The bot draws its whole post,
  whose status card shows the new date, then asks everyone Interested now
  who has a Discord account, those whose Going the reschedule cleared
  included, to confirm again, in a reply in the post that says the date
  changed and gives the new one.
  """

  @behaviour Bot.Discord.Infrastructure.DomainEventHandler

  alias Bot.Discord.Infrastructure.ConfirmRequests
  alias Janus.Client.EventRescheduled

  @impl true
  def critical?, do: true

  @impl true
  def handle_event(
        %EventRescheduled{data: %{event_id: event_id, schedule: schedule}} = rescheduled
      ) do
    ConfirmRequests.ask(%{
      why: :rescheduled,
      event_id: event_id,
      event_version: rescheduled.event_version,
      schedule: %{
        starts_at: schedule.starts_at,
        time_zone: schedule.time_zone,
        duration_minutes: schedule.duration_minutes
      }
    })
  end

  def handle_event(_domain_event), do: :ok
end
