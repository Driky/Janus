defmodule Bot.Discord.Infrastructure.EventListMessageTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Infrastructure.EventListMessage

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"

  # /events shows the list and its buttons redraw it through this one
  # edit: the embed, then the dropdown (a string select, component type
  # 3) in an action row of its own, then the buttons in another.
  test "draws the list as an embed, its dropdown in one action row and its buttons in the next" do
    {:ok, open} = ButtonId.new("open_listed_event")
    {:ok, refresh} = ButtonId.new("refresh_event_list")

    card = %{
      title: "Events",
      description: nil,
      fields: [%{name: "Picnic by the lake", value: "No date yet"}],
      picker: %{
        button_id: open,
        placeholder: "Open an event",
        options: [
          %{label: "Picnic by the lake", description: "No date yet · Scheduled", value: @event_id}
        ]
      },
      controls: [%{label: "Refresh", button_id: refresh}]
    }

    expected_edit = %{
      content: "",
      embeds: [%{title: "Events", fields: [%{name: "Picnic by the lake", value: "No date yet"}]}],
      components: [
        %{
          type: 1,
          components: [
            %{
              type: 3,
              custom_id: "open_listed_event",
              placeholder: "Open an event",
              options: [
                %{
                  label: "Picnic by the lake",
                  description: "No date yet · Scheduled",
                  value: @event_id
                }
              ]
            }
          ]
        },
        %{
          type: 1,
          components: [
            %{type: 2, style: 2, label: "Refresh", custom_id: "refresh_event_list"}
          ]
        }
      ]
    }

    assert EventListMessage.edit(card) == expected_edit
  end

  # Discord refuses an action row with no component, and an empty page
  # has no dropdown: the embed says why, in its description.
  test "draws a list with no event as an embed with its description, and no dropdown" do
    card = %{
      title: "Events",
      description: "No events in this Discord server yet.",
      fields: [],
      picker: nil,
      controls: []
    }

    expected_edit = %{
      content: "",
      embeds: [
        %{title: "Events", description: "No events in this Discord server yet.", fields: []}
      ],
      components: []
    }

    assert EventListMessage.edit(card) == expected_edit
  end
end
