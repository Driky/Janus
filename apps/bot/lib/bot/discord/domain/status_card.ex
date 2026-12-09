defmodule Bot.Discord.Domain.StatusCard do
  @moduledoc """
  The status card: the first message of an event post, public, edited in
  place, and the post's title and tag, all drawn from the event as the
  server says it, so a redraw converges on its current state.

  In this version the card shows the event's title, its description, when
  it takes place in its own time zone and in each viewer's (Discord
  timestamp markup), how long it lasts, how many participants are
  Interested and its organizers. It never shows money. The Going and
  Declined counts come with the stories that add those statuses, and open
  tasks with tasks. Its one button so far is Interested, on every status
  the post is drawn for, since the server says whether the event still
  takes interest; each other control comes with the feature that adds it,
  since a button with no handler would answer that it no longer works.

  Its footer is the post marker, `Event ID <event_id>`, which says which
  event the post is about: the bot holds no state, so it finds a post it
  created but could not record by that marker.
  """

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DiscordText
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventCard
  alias Bot.Discord.Domain.EventOrganizer
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.ForumLock

  @typedoc "A button under the card: its label and the ID it carries."
  @type control :: %{label: String.t(), button_id: ButtonId.t()}

  @typedoc """
  The card as an embed's parts, title, description, fields and footer,
  and the buttons under it.
  """
  @type t :: %{
          title: String.t(),
          description: String.t(),
          fields: [EventCard.field()],
          footer: String.t(),
          controls: [control(), ...]
        }

  # Never renamed: the posts already drawn carry it (see the README's
  # "Buttons").
  @declare_interest "declare_interest"

  # Discord takes a post's name of at most 100 characters, counted as
  # Unicode code points.
  @max_post_title 100

  @doc "The action of the Interested button, tied to the event. Never renamed."
  @spec declare_interest_action() :: String.t()
  def declare_interest_action, do: @declare_interest

  @doc "The status card of `event`, as the server says it is now."
  @spec card(Event.t()) :: t()
  def card(%Event{} = event) do
    %{
      title: EventCard.title(event.title),
      description: EventCard.description(event.description),
      fields:
        schedule_fields(event.schedule) ++
          [
            EventCard.field("Interested", Integer.to_string(event.interested_count)),
            EventCard.field("Organizers", organizers(event.organizers))
          ],
      footer: post_marker(event.event_id),
      controls: [control("Interested", @declare_interest, event.event_id)]
    }
  end

  @doc """
  The name of the tag the event's post carries, the status's tag as the
  forum lock spells it, or `:none` while the event is Took place, which
  the design gives no tag (an open point): the post then keeps the tag it
  has. A draft has no post.
  """
  @spec tag(Event.t()) :: {:ok, String.t()} | :none
  def tag(%Event{status: status}), do: ForumLock.status_tag(status)

  @doc """
  The post marker of the event `event_id`, the status card's footer, by
  which the bot recognises the event's post.
  """
  @spec post_marker(String.t()) :: String.t()
  def post_marker(event_id), do: "Event ID " <> event_id

  defp control(label, action, event_id) do
    {:ok, button_id} = ButtonId.new(action, event_id)
    %{label: label, button_id: button_id}
  end

  defp schedule_fields(nil), do: [EventCard.field("When", "No date yet.")]
  defp schedule_fields(%EventSchedule{} = schedule), do: EventCard.schedule_fields(schedule)

  # The server leaves out an organizer whose Person is gone, so it can name
  # none, and Discord refuses a field with an empty value.
  defp organizers([]), do: "None known."

  # A mention inside an embed shows the member and notifies nobody. Cut in
  # the middle, a mention would show as broken markup, so when they do not
  # all fit in a field, those that fit whole are listed, then how many
  # more there are.
  defp organizers(organizers) do
    names = Enum.map(organizers, &organizer/1)
    all = Enum.join(names, ", ")

    if EventCard.fits_in_field?(all),
      do: all,
      else: first_that_fit(names, length(names))
  end

  # The longest start of `names` that fits in a field with how many more
  # there are after it.
  defp first_that_fit(names, total) do
    names
    |> Enum.reduce_while([], fn name, shown ->
      more = [name | shown]

      if EventCard.fits_in_field?(listed(Enum.reverse(more), total)),
        do: {:cont, more},
        else: {:halt, shown}
    end)
    |> Enum.reverse()
    |> listed(total)
  end

  # `shown` of `total` names, then how many more there are.
  defp listed(shown, total) do
    more = total - length(shown)
    Enum.join(shown, ", ") <> " and #{more} more"
  end

  # A Person with no Discord account (a web-only Person) has nothing to
  # mention: their display name stands for them.
  defp organizer(%EventOrganizer{discord_user_id: nil, display_name: display_name}),
    do: display_name

  defp organizer(%EventOrganizer{discord_user_id: discord_user_id}), do: "<@#{discord_user_id}>"

  @doc """
  The title of the event's post: the event's title, cut to the 100
  characters (Unicode code points) Discord takes in a post's name. The
  server caps a title at 100 graphemes, which can be more characters; the
  cut keeps whole graphemes, then drops the whitespace it may leave at the
  end, which Discord would trim from the name it stores. When not even
  the first grapheme fits (a letter with over 100 combining marks), the
  title is cut at 100 characters instead, splitting that grapheme, since
  Discord refuses an empty name; the server trims a title, so its first
  character is never whitespace and that cut is never empty. The bot both
  creates the post with it and recognises its post by it, so one function
  writes it.
  """
  @spec post_title(Event.t()) :: String.t()
  def post_title(%Event{title: title}) do
    case title |> DiscordText.whole_graphemes(@max_post_title) |> String.trim_trailing() do
      "" -> title |> DiscordText.characters(@max_post_title) |> String.trim_trailing()
      cut -> cut
    end
  end
end
