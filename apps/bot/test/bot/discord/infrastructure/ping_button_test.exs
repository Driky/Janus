defmodule Bot.Discord.Infrastructure.PingButtonTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Infrastructure.PingButton

  # Discord keeps the custom ID on every /ping reply already posted, and a
  # click hands back only that. Changing it would leave those buttons with
  # no route, so this pins it.
  test "the Ping again button's custom ID is exactly ping" do
    expected_custom_id = "ping"

    assert ButtonId.encode(PingButton.button_id()) == expected_custom_id
  end
end
