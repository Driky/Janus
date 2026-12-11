defmodule Bot.Discord.Infrastructure.EventListMessage do
  @moduledoc """
  The event list (`Bot.Discord.Domain.EventList`) as the edit of a
  private reply: an embed, whose field values Discord renders timestamp
  markup in, then the dropdown that opens an event, a string select
  (component type 3) in an action row of its own, then the list's
  buttons in another (`Bot.Discord.Infrastructure.ButtonRow`). `/events`
  shows the list and its buttons redraw it through this one edit, so
  each shows the same card.
  """

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.EventList
  alias Bot.Discord.Infrastructure.ButtonRow

  @action_row 1
  @string_select 3

  @doc "The edit that shows `card`, replacing whatever the reply held."
  @spec edit(EventList.t()) :: map()
  def edit(card) do
    %{
      content: "",
      embeds: [embed(card)],
      components: picker(card.picker) ++ ButtonRow.components(card.controls)
    }
  end

  # A list with events has no description; Discord takes none rather
  # than an empty one.
  defp embed(%{description: nil} = card),
    do: %{title: card.title, fields: Enum.map(card.fields, &%{name: &1.name, value: &1.value})}

  defp embed(card), do: Map.put(embed(%{card | description: nil}), :description, card.description)

  # Discord refuses an action row with no component, so a list with no
  # event has no dropdown at all.
  defp picker(nil = _no_event), do: []

  defp picker(picker) do
    [
      %{
        type: @action_row,
        components: [
          %{
            type: @string_select,
            custom_id: ButtonId.encode(picker.button_id),
            placeholder: picker.placeholder,
            options: picker.options
          }
        ]
      }
    ]
  end
end
