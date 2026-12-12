defmodule Bot.Discord.Infrastructure.EventScheduledHandler do
  @moduledoc """
  The handler of `EventScheduled`: an organizer set the date of an event
  gauging interest (or picking a date), fixing it for good, so the bot
  draws its whole post, whose tag becomes Scheduled and whose status card
  shows the date fixed, with Going, then asks everyone Interested now who
  has a Discord account to confirm, in a reply in the post, the confirm
  request (`Bot.Discord.Application.AskToConfirm`, run by
  `Bot.Discord.Infrastructure.EventPosts`), logged by
  `Bot.Discord.Infrastructure.ConfirmRequests`. Every other domain event
  is left alone.

  **Critical**, by both rules: the confirm request is a mention of
  everyone Interested, a one-time effect that later handlers depend on
  (those asked follow the post and answer from it), and the drawing gives
  the post its Scheduled tag, which no later domain event redraws (a
  `RosterChanged` only edits the status card). So a failure is logged here
  as an error, with why, and returned: the dispatcher freezes the Event,
  and the server retries this domain event with a growing delay until it
  succeeds. A replay, a retry or a second bot of an overlapping deploy is
  safe: the run re-checks the event as it is now, and claims the request
  on the server before it posts, which records it per domain event (its
  Event and Event version). A run that claims it first posts it whole; a
  run that resumes the claim of one stopped part way looks in the post
  for its own request of this Event version and asks only those it did
  not ask yet; a run that finds it completed asks nobody; and a run that
  finds it held by another run, such as the other bot's, posts nothing
  and fails, so the Event freezes until the server's retry, after that
  run's lease, finds it completed or resumes it.

  What leaves nobody to ask is no failure, and never freezes the Event:
  nobody Interested with a Discord account, everyone asked already, an
  event no longer scheduled, a date a later domain event set since (a
  reschedule, which asks for itself, even back to the same date), logged
  at info; a post a
  moderator deleted, which nobody can be asked in, logged as a warning.
  A resumed request whose lookup was cut at its bound asks everyone it
  did not find asked, and warns that some may be mentioned twice, rather
  than lose the request. A read of the event after the request is posted
  that fails keeps the success, and `Bot.Discord.Infrastructure.EventPosts`
  warns. The lines name the event, the post and the Event version, never
  a member.
  """

  @behaviour Bot.Discord.Infrastructure.DomainEventHandler

  alias Bot.Discord.Infrastructure.ConfirmRequests
  alias Janus.Client.EventScheduled

  @impl true
  def critical?, do: true

  @impl true
  def handle_event(%EventScheduled{data: %{event_id: event_id, schedule: schedule}} = scheduled) do
    request = %{
      why: :date_set,
      event_id: event_id,
      event_version: scheduled.event_version,
      schedule: %{
        starts_at: schedule.starts_at,
        time_zone: schedule.time_zone,
        duration_minutes: schedule.duration_minutes
      }
    }

    ConfirmRequests.ask(request)
  end

  def handle_event(_domain_event), do: :ok
end
