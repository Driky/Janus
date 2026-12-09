defmodule Bot.Discord.Domain.InterestReplyTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.InterestReply

  # A draft never took interest, so it is not told it no longer does.
  test "says a draft is not published yet" do
    expected = "This event is not published yet."

    assert InterestReply.not_published() == expected
  end

  # Both attempts timing out may still have recorded the interest, so the
  # reply cannot say it was not; a repeat declaration records nothing more.
  test "says it could not confirm the interest and that clicking Interested again is safe" do
    expected = "Janus could not confirm your interest. Clicking Interested again is safe."

    assert InterestReply.not_confirmed() == expected
  end
end
