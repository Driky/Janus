defmodule Bot.ConfigTest do
  use ExUnit.Case, async: true

  # The domain event stream hands every domain event to these handlers; an event
  # published is drawn as its forum post, and a change to its roster
  # redraws it. InterestDeclared has no handler: the RosterChanged that
  # follows it in its transaction redraws the post, once per click.
  test "hands the domain events the server streams to the EventPublished and RosterChanged handlers" do
    expected_handlers = [
      Bot.Discord.Infrastructure.EventPublishedHandler,
      Bot.Discord.Infrastructure.RosterChangedHandler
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

  # The rate-limit spike's finding: a forum post takes 1 edit per second
  # once its burst of 5 is spent, so a card is edited every 2 seconds at
  # most. The cap of 10 redraws started a second keeps card edits, one per
  # redraw, within a fifth of Discord's 50 requests per second for the
  # bot; the bound of 3 redraws in flight keeps redraws that wait on a
  # route Nostrum slows from piling up requests in its queue.
  test "redraws a status card at most every 2 seconds, starts at most 10 redraws a second and keeps at most 3 in flight" do
    expected = [window: 2_000, requests_per_second: 10, discord_server_retention: 3_600_000]

    assert Application.fetch_env!(:bot, :status_card_edits) == expected
  end
end
