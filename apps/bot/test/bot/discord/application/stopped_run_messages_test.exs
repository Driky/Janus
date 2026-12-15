defmodule Bot.Discord.Application.StoppedRunMessagesTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Application.StoppedRunMessages
  alias Bot.Discord.Domain.PostMessage

  @first_claimed_at ~U[2026-12-01 18:30:00Z]
  # A minute before the effect was first claimed, as a message ID: a
  # snowflake counts its creation time from Discord's epoch, and the
  # minute allows for Discord's clock and the database's to differ.
  @a_minute_before "1577391080079360000"

  test "reads the messages posted from a minute before the effect was first claimed" do
    posted = [message(1_577_391_080_079_360_001)]
    read_page = fn @a_minute_before -> {:ok, posted} end

    assert StoppedRunMessages.since(@first_claimed_at, read_page) == {:ok, posted}
  end

  # Discord gives at most 100 messages a page: a full page may have more
  # after it, read from its greatest ID on.
  test "reads on past a full page, from its greatest ID" do
    full_page = for n <- 100..1//-1, do: message(1_577_391_080_079_360_000 + n)
    last_of_page = "1577391080079360100"
    next_page = [message(1_577_391_080_079_360_101)]

    read_page = fn
      @a_minute_before -> {:ok, full_page}
      ^last_of_page -> {:ok, next_page}
    end

    assert StoppedRunMessages.since(@first_claimed_at, read_page) ==
             {:ok, next_page ++ full_page}
  end

  # A channel with more since than 5 full pages: the lookup stops, and says
  # so, since the caller cannot tell what it did not read.
  test "is cut after 5 full pages, saying so" do
    read_page = fn after_id ->
      first = String.to_integer(after_id)
      {:ok, for(n <- 1..100, do: message(first + n))}
    end

    assert {:cut, read} = StoppedRunMessages.since(@first_claimed_at, read_page)
    assert length(read) == StoppedRunMessages.most_read()
  end

  # What the log says of a lookup that was cut.
  test "reads at most 500 messages" do
    assert StoppedRunMessages.most_read() == 500
  end

  test "gives back the refusal of a page" do
    refusal = {:error, :unknown_channel}

    assert StoppedRunMessages.since(@first_claimed_at, fn _after_id -> refusal end) == refusal
  end

  defp message(id) do
    %PostMessage{
      id: Integer.to_string(id),
      own?: false,
      content: "See you there",
      footer: nil
    }
  end
end
