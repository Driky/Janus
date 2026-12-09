defmodule Bot.Discord.Domain.InterestReplyTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.InterestReply

  # A draft never took interest, so it is not told it no longer does.
  test "says a draft is not published yet" do
    expected = "This event is not published yet."

    assert InterestReply.not_published() == expected
  end
end
