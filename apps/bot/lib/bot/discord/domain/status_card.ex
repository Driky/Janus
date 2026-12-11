defmodule Bot.Discord.Domain.StatusCard do
  @moduledoc """
  The status card: the first message of an event post, public, edited in
  place, and the post's title and tag, all drawn from the event as the
  server says it, so a redraw converges on its current state.

  In this version the card shows the event's title, its description, when
  it takes place in its own time zone and in each viewer's (Discord
  timestamp markup), how long it lasts, where it takes place (or that no
  place is set yet), how many participants are Interested, as the server's
  participation counts give it (every participant, so it can briefly
  disagree with the Overview tab's count, taken from the roster), and its
  organizers. It never shows money. The Going and Declined counts come
  with the stories that add those statuses, and open tasks with tasks. A
  cancelled event's card leads its description with the line "Cancelled:
  this event is off.", and a done event's with "Done: this event took
  place.", the whole cut to what Discord takes. Discord
  refuses an embed whose texts add up to more than 6000 characters, which
  a description at its longest beside a place and organizers at a field's
  longest would pass, so the description gives way: it is cut to the room
  the other parts leave. Its buttons so far are Interested, then Details,
  which opens the clicker's personal event view, on every status the post
  is drawn for but Cancelled and Done, since the server says whether the
  event still takes interest; a cancelled or done event takes none, so
  its card offers Details alone. Each other control comes with the feature that adds it,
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
  @open_event_view "open_event_view"

  # Discord takes a post's name of at most 100 characters, counted as
  # Unicode code points.
  @max_post_title 100

  @doc "The action of the Interested button, tied to the event. Never renamed."
  @spec declare_interest_action() :: String.t()
  def declare_interest_action, do: @declare_interest

  @doc """
  The action of the Details button, tied to the event, which opens the
  clicker's personal event view. Never renamed.
  """
  @spec open_event_view_action() :: String.t()
  def open_event_view_action, do: @open_event_view

  @doc "The status card of `event`, as the server says it is now."
  @spec card(Event.t()) :: t()
  def card(%Event{} = event) do
    title = EventCard.title(event.title)
    footer = post_marker(event.event_id)

    fields =
      schedule_fields(event.mode, event.schedule) ++
        [
          EventCard.field("Where", EventCard.place(event.place)),
          EventCard.field("Interested", Integer.to_string(event.interested_count)),
          EventCard.field("Organizers", organizers(event.organizers))
        ]

    room =
      EventCard.description_room([title, footer | Enum.flat_map(fields, &[&1.name, &1.value])])

    %{
      title: title,
      description: event |> description() |> DiscordText.cut(room),
      fields: fields,
      footer: footer,
      controls: controls(event)
    }
  end

  # A cancelled event takes no more interest, nor a done one (the server
  # refuses it); Details still shows what it was.
  defp controls(%Event{status: status, event_id: event_id}) when status in ["cancelled", "done"],
    do: [control("Details", @open_event_view, event_id)]

  defp controls(%Event{event_id: event_id}),
    do: [
      control("Interested", @declare_interest, event_id),
      control("Details", @open_event_view, event_id)
    ]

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

  defp description(%Event{status: "cancelled", description: description}),
    do: EventCard.description("Cancelled: this event is off.", description)

  defp description(%Event{status: "done", description: description}),
    do: EventCard.description("Done: this event took place.", description)

  defp description(%Event{description: description}), do: EventCard.description(description)

  defp control(label, action, event_id) do
    {:ok, button_id} = ButtonId.new(action, event_id)
    %{label: label, button_id: button_id}
  end

  defp schedule_fields(_mode, nil), do: [EventCard.field("When", "No date yet.")]

  defp schedule_fields(mode, %EventSchedule{} = schedule),
    do: EventCard.schedule_fields(mode, schedule)

  # The server leaves out an organizer whose Person is gone, so it can name
  # none, and Discord refuses a field with an empty value.
  defp organizers([]), do: "None known."

  defp organizers(organizers) do
    organizers
    |> Enum.map(fn %EventOrganizer{} = organizer ->
      EventCard.person(organizer.discord_user_id, organizer.display_name)
    end)
    |> EventCard.names_that_fit()
  end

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
