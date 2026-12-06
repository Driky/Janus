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

  @doc "The title of the event's post: the event's title."
  @spec post_title(Event.t()) :: String.t()
  def post_title(%Event{title: title}), do: title
end
