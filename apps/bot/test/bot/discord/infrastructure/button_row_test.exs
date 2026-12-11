defmodule Bot.Discord.Infrastructure.ButtonRowTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Infrastructure.ButtonRow

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"

  # Discord draws style 4 red, style 2 grey: a control whose effect is
  # public and cannot be undone asks for the first.
  test "renders a danger control as a danger-style button, and any other as a secondary one" do
    {:ok, refresh} = ButtonId.new("refresh_setup_card", @event_id)
    {:ok, cancel} = ButtonId.new("cancel_event", @event_id)

    controls = [
      %{label: "Refresh", button_id: refresh},
      %{label: "Cancel event", button_id: cancel, style: :danger}
    ]

    expected_components = [
      %{
        type: 1,
        components: [
          %{type: 2, style: 2, label: "Refresh", custom_id: "refresh_setup_card:#{@event_id}"},
          %{type: 2, style: 4, label: "Cancel event", custom_id: "cancel_event:#{@event_id}"}
        ]
      }
    ]

    assert ButtonRow.components(controls) == expected_components
  end

  # Discord refuses an action row with no button in it, as on a line that
  # leaves nothing to click.
  test "draws no component at all for no control" do
    assert ButtonRow.components([]) == []
  end
end
