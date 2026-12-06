defmodule Bot.Discord.Domain.SetupCard do
  @moduledoc """
  The private setup card an organizer sees once they drafted an event, and
  each time they refresh or publish it: the event as it is, where its
  forum post is once it is published, and the controls to set it up,
  Publish while it is a draft, then Refresh. Only the organizer sees it,
  so it is a snapshot. Discord lets the bot edit it for 15 minutes after
  the interaction that drew it, and each Refresh click is a new one, so it
  stays refreshable for as long as the organizer still sees it.
  """

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.EventTime

  @typedoc "A field of the card: its name and its value, which may hold timestamp markup."
  @type field :: %{name: String.t(), value: String.t()}

  @typedoc "A button under the card: its label and the ID it carries."
  @type control :: %{label: String.t(), button_id: ButtonId.t()}

  @typedoc """
  The card as an embed's parts (title, description, fields and footer) and
  the buttons under it, in order.
  """
  @type t :: %{
          title: String.t(),
          description: String.t(),
          fields: [field()],
          footer: String.t(),
          controls: [control(), ...]
        }

  # Never renamed: the cards already posted carry it (see the README's
  # "Buttons").
  @refresh "refresh_setup_card"
  @publish "publish_event"

  @doc "The action of the Refresh button, tied to the event. Never renamed."
  @spec refresh_action() :: String.t()
  def refresh_action, do: @refresh

  @doc "The action of the Publish button, tied to the event. Never renamed."
  @spec publish_action() :: String.t()
  def publish_action, do: @publish

  @doc """
  The card of `event`, as the server lets its organizer see it. A draft's
  footer says only its organizers see it; a card still on screen once its
  event moved on in its lifecycle says the event's status instead.
  """
  @spec card(Event.t()) :: t()
  def card(%Event{} = event) do
    %{
      title: event.title,
      description: description(event.description),
      fields: schedule_fields(event.schedule) ++ forum_post_fields(event.forum_post),
      footer: footer(event.status),
      controls: controls(event)
    }
  end

  @doc """
  What the card shows once its event is no longer available to the Person:
  deleted, or a draft they no longer organize, which the server does not
  tell apart.
  """
  @spec no_longer_available() :: String.t()
  def no_longer_available, do: "This event is no longer available to you."

  @doc """
  What the member is told, privately, when a refresh failed and the card
  was left as it was: the server could not be reached, failed, or could
  not say who acts (`:unavailable`), refused (`:rejected`), or the bot
  crashed (`:crashed`).
  """
  @spec refresh_failure(:unavailable | :rejected | :crashed) :: String.t()
  def refresh_failure(:unavailable),
    do:
      "Could not refresh this card: the server could not be reached or failed. " <>
        "Try again in a moment."

  def refresh_failure(:rejected),
    do:
      "Could not refresh this card: the server refused. Ask whoever runs the bot, " <>
        "whose log says why."

  def refresh_failure(:crashed),
    do:
      "Could not refresh this card: something went wrong in the bot. Try again, and if " <>
        "it happens again, ask whoever runs the bot."

  @doc """
  What the member is told, privately, when a click on Publish did not
  publish and the card was left as it was: the Discord server has no
  forum channel yet, which a server admin sets with `/setup`
  (`:no_forum_channel`); the event was published already but reading it
  again to redraw the card failed (`:already_published`); or as for a
  refresh.
  """
  @spec publish_failure(
          :no_forum_channel
          | :already_published
          | :unavailable
          | :rejected
          | :crashed
        ) :: String.t()
  def publish_failure(:no_forum_channel),
    do:
      "Could not publish this event: this Discord server has no forum for events yet. " <>
        "A server admin must run /setup first, then click Publish again."

  def publish_failure(:already_published),
    do:
      "This event is already published, but the bot could not read it again just now. " <>
        "Refresh this card to see it."

  def publish_failure(:unavailable),
    do:
      "Could not publish this event: the server could not be reached or failed. " <>
        "Try again in a moment."

  def publish_failure(:rejected),
    do:
      "Could not publish this event: the server refused. Ask whoever runs the bot, " <>
        "whose log says why."

  def publish_failure(:crashed),
    do:
      "Could not publish this event: something went wrong in the bot. Try again, and if " <>
        "it happens again, ask whoever runs the bot."

  # Where a published event is posted, as a channel mention, which Discord
  # shows as the post's title and links to. A draft has no post.
  defp forum_post_fields(nil), do: []

  # The bot creates the post from the stream once the event is published;
  # until the server has its ID, the card says it is coming, in the forum
  # fixed at publish.
  defp forum_post_fields(%EventForumPost{post_id: nil, forum_channel_id: forum_channel_id}),
    do: [
      %{
        name: "Forum post",
        value: "On its way to <##{forum_channel_id}>. Refresh this card to see it."
      }
    ]

  defp forum_post_fields(%EventForumPost{post_id: post_id}),
    do: [%{name: "Forum post", value: "<##{post_id}>"}]

  # An event with no start yet (a call for interest, a date poll) has
  # nothing to show in either zone, nor a duration.
  defp schedule_fields(nil), do: [%{name: "When", value: "No start yet."}]

  defp schedule_fields(%EventSchedule{} = schedule) do
    [
      %{
        name: "When",
        value:
          EventTime.local_span(schedule) <>
            "\nIn your time zone: " <> EventTime.start_for_viewer(schedule)
      },
      %{name: "Duration", value: EventTime.duration(schedule.duration_minutes)}
    ]
  end

  defp footer("draft"), do: "Draft: only its organizers see it until it is published."

  # The status as the server names it, in words: `gauging_interest` is
  # "gauging interest".
  defp footer(status), do: "Status: " <> String.replace(status, "_", " ") <> "."

  # The card's buttons, in order. Each is tied to the event, so the click
  # says which event it is about. Only a draft can be published.
  defp controls(%Event{status: "draft", event_id: event_id}) do
    [control("Publish", @publish, event_id), control("Refresh", @refresh, event_id)]
  end

  defp controls(%Event{event_id: event_id}), do: [control("Refresh", @refresh, event_id)]

  defp control(label, action, event_id) do
    {:ok, button_id} = ButtonId.new(action, event_id)
    %{label: label, button_id: button_id}
  end

  # Discord refuses an embed whose description is empty, and trims one
  # that is only whitespace to nothing.
  defp description(description) do
    if String.trim(description) == "", do: "No description yet.", else: description
  end
end
