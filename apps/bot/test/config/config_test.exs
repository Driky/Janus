defmodule Bot.ConfigTest do
  use ExUnit.Case, async: true

  # The domain event stream hands every domain event to these handlers; an event
  # published is drawn as its forum post, a Person who declares interest
  # or confirms Going follows it, a change to its roster redraws it, a
  # decline redraws it too, since one by a Person who had no participation
  # changes the Declined count and records no RosterChanged, an event
  # cancelled has its post redrawn, closed and locked, a place set redraws
  # its status card, an event archived as done has its post redrawn,
  # closed and locked, an event whose date is set has its post drawn and
  # everyone Interested asked to confirm, a participant who withdrew
  # is told to the organizers in the post, and an event rescheduled has
  # its post drawn with the new date and everyone Interested asked to
  # confirm again, an event whose date poll was opened has its post drawn
  # with the poll and the Picking a date tag, one whose date poll closed
  # has its post drawn saying so, its organizers told by direct message
  # when the deadline closed it, and each ballot cast or changed redraws
  # the tally on its status card. The RosterChanged that follows
  # AttendanceConfirmed in its transaction redraws the post, once per
  # click.
  test "hands the domain events the server streams to the EventPublished, InterestDeclared, AttendanceConfirmed, RosterChanged, ParticipationDeclined, EventCancelled, PlaceSet, EventArchived, EventScheduled, ParticipantWithdrew, EventRescheduled, DatePollOpened, DatePollClosed, AvailabilitySubmitted and AvailabilityChanged handlers" do
    expected_handlers = [
      Bot.Discord.Infrastructure.EventPublishedHandler,
      Bot.Discord.Infrastructure.InterestDeclaredHandler,
      Bot.Discord.Infrastructure.AttendanceConfirmedHandler,
      Bot.Discord.Infrastructure.RosterChangedHandler,
      Bot.Discord.Infrastructure.ParticipationDeclinedHandler,
      Bot.Discord.Infrastructure.EventCancelledHandler,
      Bot.Discord.Infrastructure.PlaceSetHandler,
      Bot.Discord.Infrastructure.EventArchivedHandler,
      Bot.Discord.Infrastructure.EventScheduledHandler,
      Bot.Discord.Infrastructure.ParticipantWithdrewHandler,
      Bot.Discord.Infrastructure.EventRescheduledHandler,
      Bot.Discord.Infrastructure.DatePollOpenedHandler,
      Bot.Discord.Infrastructure.DatePollClosedHandler,
      Bot.Discord.Infrastructure.DatePollBumpDueHandler,
      Bot.Discord.Infrastructure.AvailabilitySubmittedHandler,
      Bot.Discord.Infrastructure.AvailabilityChangedHandler
    ]

    assert Application.fetch_env!(:bot, :domain_event_handlers) == expected_handlers
  end

  # Every line logged while an interaction is handled names it, so the
  # lines of one interaction can be told apart from another's and matched
  # with how it ended.
  test "writes the interaction's ID in every log line logged while it is handled" do
    assert :interaction_id in Application.fetch_env!(:logger, :default_formatter)[:metadata]
  end

  # Drawing an event post takes about eight Discord and server calls (up
  # to about fifteen when another run's post won the record), the forum's
  # listing to look for the post and to sweep included, and Nostrum
  # pauses every request for up to 5 seconds on a 429.
  test "gives each domain event handler 15 seconds per domain event" do
    expected_timeout = 15_000

    assert Application.fetch_env!(:bot, :domain_event_stream)[:handler_timeout] ==
             expected_timeout
  end

  # A claim of a one-time effect, such as a confirm request, outlasts the
  # run, which the handler timeout ends, by 10 seconds for its last
  # Discord requests to land (Nostrum holds a request up to 5 seconds on
  # a 429), and ends before the server's first retry of a frozen Event, 30
  # seconds after a failure, so that retry resumes it rather than being
  # held off.
  test "holds a one-time effect's claim 10 seconds past the handler timeout" do
    margin = 10_000
    handler_timeout = Application.fetch_env!(:bot, :domain_event_stream)[:handler_timeout]

    assert Application.fetch_env!(:bot, :event_post)[:one_time_effect_lease] ==
             handler_timeout + margin
  end

  # The rate-limit spike's finding: a forum post takes 1 edit per second
  # once its burst of 5 is spent, so a card is edited every 2 seconds at
  # most. The budget of 20 Discord requests a second, 40 percent of
  # Discord's global 50, keeps about 40 constantly busy cards at full
  # speed and leaves 30 for mentions, digests and the bot's other writes
  # (interaction replies are not bound to the global limit). An event's
  # Discord server is kept an hour after its card last changed.
  test "redraws a status card at most every 2 seconds, within 20 Discord requests a second, keeping an event's Discord server an hour" do
    expected = [window: 2_000, requests_per_second: 20, discord_server_retention: 3_600_000]

    assert Application.fetch_env!(:bot, :status_card_edits) == expected
  end
end
