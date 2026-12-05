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

  # The other tests expect PingButton.components() on the reply, so this is
  # the one place that pins what Discord gets: one action row (type 1)
  # holding one secondary (style 2) button (type 2) with the custom ID ping.
  test "puts one secondary Ping again button under the reply" do
    expected_components = [
      %{
        type: 1,
        components: [%{type: 2, style: 2, label: "Ping again", custom_id: "ping"}]
      }
    ]

    assert PingButton.components() == expected_components
  end
end
