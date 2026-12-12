defmodule Bot.Discord.Infrastructure.EventRescheduledHandler do
  @moduledoc """
  The handler of `EventRescheduled`: an organizer moved the date of a
  scheduled event, which turned everyone Going back to Interested, since
  their confirmation was for the old date. The bot draws its whole post,
  whose status card shows the new date, then asks everyone Interested now
  who has a Discord account, those whose Going the reschedule cleared
  included, to confirm again, in a reply in the post that says the date
  changed and gives the new one (`Bot.Discord.Application.AskToConfirm`
  with the `why` `:rescheduled`, run by
  `Bot.Discord.Infrastructure.EventPosts` and logged by
  `Bot.Discord.Infrastructure.ConfirmRequests`, as the `EventScheduled`
  handler's confirm request is). A reschedule that changed the time zone
  alone, at the same start instant for as long
  (`Bot.Discord.Domain.ConfirmRequest.asks_again?/2`, read from the
  payload's previous and new schedule), cleared nobody's Going, since the
  moment they confirmed for did not change: the post is drawn with the
  zone now stated, and nobody is asked, which the log says at info.
  Every other domain event is left alone.

  **Critical**, by both rules: the request is a mention of everyone
  Interested, a one-time effect later handlers depend on, and when nobody
  was Going no `RosterChanged` follows the reschedule, so no later domain
  event would draw the new date on the status card. A failure freezes the
  Event, and the server retries it. A replay, a retry or a second bot of
  an overlapping deploy is safe, by the confirm request's own rules: the
  request is claimed on the server as a one-time effect of this domain
  event (its Event and Event version, which its marker names too), and
  the run asks nobody once the event is no longer scheduled, or a later
  domain event set its date (the server numbers the event's date with the
  Event version of the domain event that set it, and a later reschedule
  asks for itself, even one back to the same date), or nobody Interested
  has a Discord account. The `EventScheduled` handler makes the same
  check, so a request left unfinished, a date set or an earlier
  reschedule, asks nobody once another domain event set the date: one
  date, one mention of everyone Interested.
  """

  @behaviour Bot.Discord.Infrastructure.DomainEventHandler

  alias Bot.Discord.Domain.ConfirmRequest
  alias Bot.Discord.Infrastructure.ConfirmRequests
  alias Janus.Client.EventRescheduled

  @impl true
  def critical?, do: true

  @impl true
  def handle_event(
        %EventRescheduled{data: %{event_id: event_id, schedule: schedule} = data} = rescheduled
      ) do
    request = %{
      why: :rescheduled,
      event_id: event_id,
      event_version: rescheduled.event_version,
      schedule: %{
        starts_at: schedule.starts_at,
        time_zone: schedule.time_zone,
        duration_minutes: schedule.duration_minutes
      }
    }

    if ConfirmRequest.asks_again?(data.previous_schedule, schedule),
      do: ConfirmRequests.ask(request),
      else: ConfirmRequests.draw_without_asking(request, :same_moment)
  end

  def handle_event(_domain_event), do: :ok
end
