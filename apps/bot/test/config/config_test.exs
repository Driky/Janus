defmodule Bot.ConfigTest do
  use ExUnit.Case, async: true

  # The domain event stream hands every domain event to these handlers; an event
  # published is drawn as its forum post.
  test "hands the domain events the server streams to the EventPublished handler" do
    expected_handlers = [Bot.Discord.Infrastructure.EventPublishedHandler]

    assert Application.fetch_env!(:bot, :domain_event_handlers) == expected_handlers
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
end
