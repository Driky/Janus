defmodule Bot.Discord.Domain.ButtonIdTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.ButtonId

  # The pinned post's buttons, such as New event, belong to no event.
  test "encodes a button not tied to an event as its action alone" do
    action = "new_event"
    expected_custom_id = "new_event"

    {:ok, button_id} = ButtonId.new(action)

    assert ButtonId.encode(button_id) == expected_custom_id
  end

  test "encodes an event's button as its action and the event ID joined by a colon" do
    action = "interested"
    event_id = "0193f1a2-7b3c-7def-8123-456789abcdef"
    expected_custom_id = "interested:0193f1a2-7b3c-7def-8123-456789abcdef"

    {:ok, button_id} = ButtonId.new(action, event_id)

    assert ButtonId.encode(button_id) == expected_custom_id
  end
end
