defmodule Bot.ConfigTest do
  use ExUnit.Case, async: true

  # The domain event stream hands every event to these handlers; an event
  # published is drawn as its forum post.
  test "hands the domain events the server streams to the EventPublished handler" do
    expected_handlers = [Bot.Discord.Infrastructure.EventPublishedHandler]

    assert Application.fetch_env!(:bot, :domain_event_handlers) == expected_handlers
  end

  # Drawing an event post takes about six Discord and server calls, and
  # Nostrum pauses every request for up to 5 seconds on a 429.
  test "gives each domain event handler 15 seconds per event" do
    expected_timeout = 15_000

    assert Application.fetch_env!(:bot, :domain_event_stream)[:handler_timeout] ==
             expected_timeout
  end
end
