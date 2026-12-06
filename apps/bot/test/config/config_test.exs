defmodule Bot.ConfigTest do
  use ExUnit.Case, async: true

  # The domain event stream hands every event to these handlers; an event
  # published is drawn as its forum post.
  test "hands the domain events the server streams to the EventPublished handler" do
    expected_handlers = [Bot.Discord.Infrastructure.EventPublishedHandler]

    assert Application.fetch_env!(:bot, :domain_event_handlers) == expected_handlers
  end
end
