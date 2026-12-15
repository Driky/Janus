defmodule Bot.Discord.Infrastructure.DiscordRefusalTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Infrastructure.DiscordRefusal
  alias Nostrum.Error.ApiError

  # A moderator can delete an event's post; the bot then leaves it be.
  test "reads Discord's Unknown Channel as a channel that no longer exists" do
    error = %ApiError{status_code: 404, response: %{code: 10_003, message: "Unknown Channel"}}

    assert DiscordRefusal.from_error(error) == :unknown_channel
  end

  # Discord closes a post that goes quiet and refuses to edit a message in
  # it; the bot reopens the post on that refusal and edits again.
  test "reads Discord's refusal of an operation on an archived thread as a post closed" do
    error = %ApiError{
      status_code: 400,
      response: %{code: 50_083, message: "Operation cannot be performed on an archived thread"}
    }

    assert DiscordRefusal.from_error(error) == :post_closed
  end

  # Discord failing on its side, limiting the bot's rate past what Nostrum
  # waits out, or the connection dying: a moment later it may succeed.
  for {label, error} <- [
        {"a 5xx", %ApiError{status_code: 503, response: "Service Unavailable"}},
        {"a 429",
         %ApiError{status_code: 429, response: %{message: "You are being rate limited."}}},
        {"a connection that died", {:connection_died, :closed}},
        {"a timeout", :timeout}
      ] do
    test "reads #{label} as Discord unavailable for a moment, keeping the error for the log" do
      error = unquote(Macro.escape(error))

      assert DiscordRefusal.from_error(error) == {:discord_unavailable, error}
    end
  end

  # A bot that opens many direct message channels at once is told to slow
  # down, with a 400 rather than a 429: a limit that passes, not a refusal
  # of the Discord user the channel was for.
  test "reads direct messages opened too fast as Discord unavailable for a moment" do
    error = %ApiError{
      status_code: 400,
      response: %{code: 40_003, message: "You are opening direct messages too fast"}
    }

    assert DiscordRefusal.from_error(error) == {:discord_unavailable, error}
  end

  # Nostrum's ApiError leaves its status code nil unless it is given one,
  # and Erlang orders an atom above every number, so nil >= 500 holds.
  test "keeps an API error with no status code as it is, not as Discord unavailable" do
    error = %ApiError{status_code: nil, response: "no status"}

    assert DiscordRefusal.from_error(error) == error
  end
end
