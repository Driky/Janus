defmodule Bot.Discord.Domain.StatusCard do
  @moduledoc """
  The status card: the first message of an event post, public, edited in
  place, and the post's title and tag, all drawn from the event as the
  server says it, so a redraw converges on its current state.

  In this version the card shows the event's title, its description, when
  it takes place in its own time zone and in each viewer's (Discord
  timestamp markup), how long it lasts and its organizers. It never shows
  money. It shows no counts and no open tasks yet, since no participation
  or task exists yet: the stories that add them add their lines. It has no
  buttons yet either: each control comes with its story, since a button
  with no handler would answer that it no longer works.

  Its footer is the post marker, `Event ID <event_id>`, which says which
  event the post is about: the bot holds no state, so it finds a post it
  created but could not record by that marker.
  """

  alias Bot.Discord.Domain.Event

  # Discord takes a post's name of at most 100 characters, counted as
  # Unicode code points.
  @max_post_title 100

  @doc """
  The title of the event's post: the event's title, cut to the 100
  characters (Unicode code points) Discord takes in a post's name. The
  server caps a title at 100 graphemes, which can be more characters; the
  cut keeps whole graphemes only. The bot both creates the post with it
  and recognises its post by it, so one function writes it.
  """
  @spec post_title(Event.t()) :: String.t()
  def post_title(%Event{title: title}) do
    title
    |> String.graphemes()
    |> Enum.reduce_while({"", 0}, fn grapheme, {kept, length} ->
      length = length + length(String.to_charlist(grapheme))

      if length <= @max_post_title,
        do: {:cont, {kept <> grapheme, length}},
        else: {:halt, {kept, length}}
    end)
    |> elem(0)
  end
end
