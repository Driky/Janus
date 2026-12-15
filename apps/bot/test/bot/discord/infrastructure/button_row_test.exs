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

  # Discord refuses an action row of more than five buttons, and the setup
  # card of an event picking a date has six.
  for {count, sizes} <- [{5, [5]}, {6, [5, 1]}, {11, [5, 5, 1]}] do
    test "draws #{count} controls in rows of #{Enum.join(sizes, ", ")}, in order" do
      {:ok, button_id} = ButtonId.new("refresh_setup_card", @event_id)
      labels = for number <- 1..unquote(count), do: "Control #{number}"
      controls = for label <- labels, do: %{label: label, button_id: button_id}

      rows = ButtonRow.components(controls)

      assert Enum.map(rows, &{&1.type, length(&1.components)}) ==
               for(size <- unquote(sizes), do: {1, size})

      assert Enum.flat_map(rows, fn row -> Enum.map(row.components, & &1.label) end) == labels
    end
  end

  # Discord refuses an action row with no button in it, as on a line that
  # leaves nothing to click.
  test "draws no component at all for no control" do
    assert ButtonRow.components([]) == []
  end
end
