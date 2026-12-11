defmodule Bot.Discord.Domain.DiscordTextTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Bot.Discord.Domain.DiscordText

  # ASCII punctuation, where every rule of Discord's markdown starts, and
  # the text around it: letters, digits, spaces, a line break, a letter
  # and an emoji outside ASCII.
  @typed_characters [?\s..?~, ?\n, ?é, 0x1F389]

  # Discord's markdown reads a backslash before ASCII punctuation as that
  # character itself, and any other ASCII punctuation as markup it may
  # act on: text escaped for a message's content reads back as typed,
  # with no character left to act on.
  property "escapes text so that Discord's markdown reads it back as typed, with no markup left" do
    check all text <- string(@typed_characters) do
      assert markdown_read(DiscordText.escape_markdown(text)) == {:ok, text}
    end
  end

  # What Discord's markdown shows of `content`, when no character in it
  # can be markup: `{:markup, character}` for the first one that can.
  defp markdown_read(content), do: markdown_read(String.to_charlist(content), [])

  defp markdown_read([], shown), do: {:ok, shown |> Enum.reverse() |> List.to_string()}

  defp markdown_read([?\\, character | rest], shown) when character in ?!..?~ do
    if punctuation?(character),
      do: markdown_read(rest, [character | shown]),
      else: {:markup, ?\\}
  end

  defp markdown_read([character | rest], shown) do
    if punctuation?(character),
      do: {:markup, character},
      else: markdown_read(rest, [character | shown])
  end

  defp punctuation?(character),
    do: character in ?!..?/ or character in ?:..?@ or character in ?[..?` or character in ?{..?~
end
