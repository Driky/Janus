defmodule Bot.Discord.Domain.DiscordText do
  @moduledoc """
  Discord's limits on the text the bot writes, counted as Discord counts
  them, in characters that are Unicode code points: a grapheme people see
  as one character (an accented letter written with a combining accent,
  an emoji with a skin tone, a flag) can be several. Text over a limit is
  refused, so the bot cuts it first, never splitting a grapheme.
  """

  @ellipsis "…"

  @doc """
  `text` within `max` characters: as it is when it fits, else its longest
  start of whole graphemes that fits with an ellipsis after it, the
  whitespace the cut may leave at its end dropped.
  """
  @spec cut(String.t(), pos_integer()) :: String.t()
  def cut(text, max) do
    if character_count(text) <= max,
      do: text,
      else: String.trim_trailing(whole_graphemes(text, max - 1)) <> @ellipsis
  end

  @doc "The longest start of `text` made of whole graphemes within `max` characters."
  @spec whole_graphemes(String.t(), non_neg_integer()) :: String.t()
  def whole_graphemes(text, max) do
    text
    |> String.graphemes()
    |> Enum.reduce_while({"", 0}, fn grapheme, {kept, count} ->
      count = count + character_count(grapheme)

      if count <= max,
        do: {:cont, {kept <> grapheme, count}},
        else: {:halt, {kept, count}}
    end)
    |> elem(0)
  end

  @doc "The first `max` characters of `text`, which may split a grapheme."
  @spec characters(String.t(), non_neg_integer()) :: String.t()
  def characters(text, max),
    do: text |> String.to_charlist() |> Enum.take(max) |> List.to_string()

  # Discord's markdown takes a backslash before any ASCII punctuation as
  # that character itself: escaping every one of them covers each rule
  # (bold, italics, code, strikethrough, spoilers, headings, quotes,
  # lists, links, mentions) without tracking which character starts which.
  @markdown_characters ~r/[!-\/:-@\[-`{-~]/

  @doc """
  `text` as it is written into a message's content, which Discord reads
  as markdown: every ASCII punctuation character is escaped with a
  backslash, so Discord shows it as typed and gives it no meaning.
  """
  @spec escape_markdown(String.t()) :: String.t()
  def escape_markdown(text), do: Regex.replace(@markdown_characters, text, "\\\\\\0")

  @doc """
  `text` escaped as `escape_markdown/1` escapes it, within `max`
  characters: as it is when it fits, else the escape of its longest start
  of whole graphemes that fits with an ellipsis after it, the whitespace
  the cut may leave at its end dropped. The cut falls between graphemes
  of `text`, so never between a backslash and the character it escapes.
  """
  @spec escape_markdown_within(String.t(), pos_integer()) :: String.t()
  def escape_markdown_within(text, max) do
    escaped = escape_markdown(text)

    if character_count(escaped) <= max,
      do: escaped,
      else: escaped_start(String.trim_trailing(text), max - 1) <> @ellipsis
  end

  # The escape of the longest start of whole graphemes of `text` whose
  # escape fits within `max` characters, its trailing whitespace dropped.
  defp escaped_start(text, max) do
    text
    |> String.graphemes()
    |> Enum.reduce_while("", fn grapheme, kept ->
      if character_count(escape_markdown(kept <> grapheme)) <= max,
        do: {:cont, kept <> grapheme},
        else: {:halt, kept}
    end)
    |> String.trim_trailing()
    |> escape_markdown()
  end

  @doc "How many characters (code points) Discord counts in `text`."
  @spec character_count(String.t()) :: non_neg_integer()
  def character_count(text), do: text |> String.to_charlist() |> length()
end
