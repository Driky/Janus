defmodule Bot.Discord.Infrastructure.EventListMessage do
  @moduledoc """
  The event list (`Bot.Discord.Domain.EventList`) as the edit of a
  private reply: an embed, whose field values Discord renders timestamp
  markup in, then the dropdown that opens an event, a string select
  (component type 3) in an action row of its own, then the list's
  buttons in another (`Bot.Discord.Infrastructure.ButtonRow`). `/events`
  shows the list and its buttons redraw it through this one edit, so
  each shows the same card. A pick in its dropdown is acknowledged with
  an update that draws it again as the pick handed it back
  (`as_received/1`), to clear the pick.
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

  @doc """
  The update that draws again the event list a pick in its dropdown came
  from, the data of the pick's acknowledgement, `message` as Discord
  handed it back: its embeds and components as received, Nostrum's
  structs turned back into maps, without the fields Discord left out, a
  message's embeds or components among them, which the update then
  leaves as they are rather than send as null. Discord
  keeps the option picked shown in the dropdown until its message is
  edited, and sends no interaction for that option picked again, so the
  update clears the pick and lets the member pick the same event again.
  """
  @spec as_received(Nostrum.Struct.Message.t()) :: map()
  def as_received(message),
    do: received(%{embeds: message.embeds, components: message.components})

  defp received(list) when is_list(list), do: Enum.map(list, &received/1)
  defp received(%_struct{} = struct), do: struct |> Map.from_struct() |> received()

  defp received(%{} = map),
    do: for({key, value} <- map, value != nil, into: %{}, do: {key, received(value)})

  defp received(value), do: value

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
