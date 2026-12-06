defmodule Bot.Discord.Infrastructure.DiscordRefusalTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Infrastructure.DiscordRefusal
  alias Nostrum.Error.ApiError

  # A moderator can delete an event's post; the bot then leaves it be.
  test "reads Discord's Unknown Channel as a channel that no longer exists" do
    error = %ApiError{status_code: 404, response: %{code: 10_003, message: "Unknown Channel"}}

    assert DiscordRefusal.from_error(error) == :unknown_channel
  end
end
