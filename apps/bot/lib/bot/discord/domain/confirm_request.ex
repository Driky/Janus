defmodule Bot.Discord.Domain.ConfirmRequest do
  @moduledoc """
  The confirm request: once an event's date is set, the bot asks everyone
  Interested to confirm, in a reply in the event post, a milestone. It says
  the date is set, gives it as the status card does (in the event's own
  zone, and in each viewer's through Discord timestamp markup), mentions
  those it asks, and offers the status card's Going and Can't make it
  buttons, whose custom IDs the existing button handlers answer. Its
  footer, the request's marker, names the Event version of the domain
  event that asked for it, which identifies exactly one domain event of
  the Event, so a replay of that domain event finds the request already
  posted.

  This module writes the messages and reads back whom a posted request
  asked, in one place, so the format is never parsed anywhere else.
  """

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.EventCard
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.StatusCard

  @intro "The date is set. Are you coming? Click Going, or Can't make it."

  @typedoc """
  One message of a confirm request: its text, which mentions those it
  asks, the Discord user IDs those mentions resolve for, its embed (a
  title, the date's fields and the marker as its footer) and its buttons.
  """
  @type message :: %{
          content: String.t(),
          mentions: [String.t()],
          embed: %{title: String.t(), fields: [EventCard.field()], footer: String.t()},
          buttons: [StatusCard.control()]
        }

  @doc """
  The messages that ask the Discord users `user_ids` to confirm that they
  come to the event `event_id`, whose date was set to `schedule` by the
  domain event of Event version `event_version`.
  """
  @spec messages(String.t(), EventSchedule.t(), pos_integer(), [String.t(), ...]) :: [message()]
  def messages(event_id, %EventSchedule{} = schedule, event_version, user_ids) do
    [
      %{
        content: @intro <> "\n" <> Enum.map_join(user_ids, " ", &"<@#{&1}>"),
        mentions: user_ids,
        embed: %{
          title: "The date is set",
          fields: EventCard.schedule_fields(schedule),
          footer: marker(event_version)
        },
        buttons: [
          button("Going", StatusCard.confirm_attendance_action(), event_id),
          button("Can't make it", StatusCard.decline_participation_action(), event_id)
        ]
      }
    ]
  end

  @doc """
  The marker of the confirm request of the domain event of Event version
  `event_version`, the footer of each of its messages.
  """
  @spec marker(pos_integer()) :: String.t()
  def marker(event_version), do: "Confirm request, Event version #{event_version}"

  defp button(label, action, event_id) do
    {:ok, button_id} = ButtonId.new(action, event_id)
    %{label: label, button_id: button_id}
  end
end
