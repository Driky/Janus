defmodule Bot.Discord.Infrastructure.OverviewTabMessageTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Infrastructure.OverviewTabMessage

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"

  # Details opens the tab and Refresh redraws it through this one edit,
  # so both show the same card, its buttons included.
  test "draws the tab's controls as buttons in one action row under its embed" do
    {:ok, refresh} = ButtonId.new("refresh_event_view", @event_id)

    tab = %{
      title: "Picnic by the lake",
      fields: [%{name: "Your status", value: "Interested"}],
      footer: "Overview",
      controls: [%{label: "Refresh", button_id: refresh}]
    }

    expected_components = [
      %{
        type: 1,
        components: [
          %{type: 2, style: 2, label: "Refresh", custom_id: "refresh_event_view:#{@event_id}"}
        ]
      }
    ]

    edit = OverviewTabMessage.edit(tab)

    assert edit.components == expected_components
  end
end
