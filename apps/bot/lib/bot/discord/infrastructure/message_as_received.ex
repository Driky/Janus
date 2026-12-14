defmodule Bot.Discord.Infrastructure.MessageAsReceived do
  @moduledoc """
  A message as Discord handed it back with a component's interaction,
  drawn again: the data of an update (interaction response type 7) that
  leaves the message as it was, its embeds and components as received,
  Nostrum's structs turned back into maps, without the fields Discord
  left out, a message's embeds or components among them, which the
  update then leaves as they are rather than send as null.

  Discord keeps what a member picked in a dropdown shown until its
  message is edited, and sends no interaction for the same pick again, so
  a pick acknowledged with this update has its dropdown cleared back to
  what it was drawn with: the event list's
  (`Bot.Discord.Infrastructure.EventListMessage`) and the Dates tab's
  (`Bot.Discord.Infrastructure.DatesTabMessage`).
  """

  @doc "The update that draws `message` again as Discord handed it back."
  @spec data(Nostrum.Struct.Message.t()) :: map()
  def data(message), do: received(%{embeds: message.embeds, components: message.components})

  defp received(list) when is_list(list), do: Enum.map(list, &received/1)
  defp received(%_struct{} = struct), do: struct |> Map.from_struct() |> received()

  defp received(%{} = map),
    do: for({key, value} <- map, value != nil, into: %{}, do: {key, received(value)})

  defp received(value), do: value
end
