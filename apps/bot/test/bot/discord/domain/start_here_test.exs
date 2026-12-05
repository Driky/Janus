defmodule Bot.Discord.Domain.StartHereTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.StartHere

  # Discord keeps the custom IDs on the pinned post, and a click hands back
  # only that: the stories that draft an event and open the to-do list
  # route exactly these actions, so this pins them.
  test "the post's buttons are New event and My to-do list, with the custom IDs new_event and my_to_do_list" do
    expected_buttons = [{"New event", "new_event"}, {"My to-do list", "my_to_do_list"}]

    buttons =
      for button <- StartHere.message().buttons,
          do: {button.label, ButtonId.encode(button.button_id)}

    assert buttons == expected_buttons
  end
end
