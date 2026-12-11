defmodule Bot.Discord.Infrastructure.EventListMessageTest do
  use ExUnit.Case, async: true

  import Bot.Test.Interactions

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.EventList
  alias Bot.Discord.Domain.EventListEntry
  alias Bot.Discord.Domain.EventListPage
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

  # A pick hands back the message it came from, the list as Discord
  # stored it, decoded into Nostrum's structs: drawn again, it is the
  # list as the bot drew it, but for the embed type Discord adds.
  test "draws again the list a pick handed back as the bot drew it, its dropdown, Newer, Older and Refresh included" do
    page = %EventListPage{
      entries: [
        %EventListEntry{
          event_id: @event_id,
          title: "Picnic by the lake",
          status: "scheduled",
          mode: :fixed_date,
          schedule: nil,
          participation_status: nil
        }
      ],
      has_older: true,
      has_newer: true
    }

    drawn = page |> EventList.card(:paged) |> EventListMessage.edit()
    embed_type = "rich"

    expected_edit = %{
      embeds: Enum.map(drawn.embeds, &Map.put(&1, :type, embed_type)),
      components: drawn.components
    }

    assert EventListMessage.as_received(as_handed_back(drawn)) == expected_edit
  end

  # Discord's message object marks its components optional, and Nostrum
  # leaves nil any key a message came without; sent as null, an edit's
  # key would not leave that part as it is.
  for key <- [:embeds, :components] do
    test "leaves out of the list drawn again its #{key}, which the message handed back came without" do
      key = unquote(key)
      message = %{event_list_message() | key => nil}

      refute Map.has_key?(EventListMessage.as_received(message), key)
    end
  end
end
