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
end
