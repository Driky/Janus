defmodule Bot.Discord.Domain.DeclineReplyTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.DeclineReply

  # A participant who declined comes back the way anyone joins, with
  # Interested, which the card offers beside Can't make it.
  test "says the member is marked as not coming and can click Interested to come back" do
    expected =
      "You are marked as not coming to this event. " <>
        "If you can make it after all, click Interested."

    assert DeclineReply.declined() == expected
  end

  # The card offers Can't make it until the event took place or was
  # cancelled, but a card drawn before can still be clicked.
  test "says an event that took place or was cancelled takes no more answers" do
    expected = "This event took place or was cancelled: it takes no more answers."

    assert DeclineReply.no_longer_open() == expected
  end
end
