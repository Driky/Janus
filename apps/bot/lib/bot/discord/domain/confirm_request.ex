defmodule Bot.Discord.Domain.ConfirmRequest do
  @moduledoc """
  The confirm request: once an event's date is set, or moved by a
  reschedule, the bot asks everyone Interested to confirm, in a reply in
  the event post, a milestone. It says the date is set, or that it
  changed (a reschedule turned those Going back to Interested, whom it
  asks again), gives it as the status card does (in the event's own
  zone, and in each viewer's through Discord timestamp markup), mentions
  those it asks, and offers the status card's Going and Can't make it
  buttons, whose custom IDs the existing button handlers answer, drawn
  for the date its domain event set: the request asks only while that
  domain event set the event's date, so its Event version is the number
  of the date (`confirm_attendance:<event_id>:<event_version>`), and a
  click on a request posted before the date moved again records nothing. Its
  footer, the request's marker, names the Event version of the domain
  event that asked for it, which identifies exactly one domain event of
  the Event, so a replay of that domain event finds the request already
  posted.

  Its messages are those of a `Bot.Discord.Domain.MentionReply`, which
  splits the mentions over them and reads back whom a posted request asked.
  """

  alias Bot.Discord.Domain.EventCard
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.MentionReply
  alias Bot.Discord.Domain.PostMessage
  alias Bot.Discord.Domain.StatusCard

  # What a request says, and its embed's title, by why it asks.
  @wording %{
    date_set: %{
      intro: "The date is set. Are you coming? Click Going, or Can't make it.",
      title: "The date is set"
    },
    rescheduled: %{
      intro: "The date changed. Can you make it on the new date? Click Going, or Can't make it.",
      title: "The date changed"
    }
  }

  @typedoc """
  A schedule as far as its moment goes: its start instant and its
  duration, whatever else it carries, such as its zone.
  """
  @type moment :: %{
          required(:starts_at) => DateTime.t(),
          required(:duration_minutes) => pos_integer(),
          optional(atom()) => term()
        }

  @typedoc """
  Why the request asks: the date was set (`EventScheduled`), or it
  changed (`EventRescheduled`), a confirmation for the old date no longer
  counting.
  """
  @type why :: :date_set | :rescheduled

  @doc """
  The messages that ask the Discord users `user_ids` to confirm that they
  come to the event `event_id`, whose date was set to `schedule`, as `why`
  says, by the domain event of Event version `event_version`.
  """
  @spec messages(why(), String.t(), EventSchedule.t(), pos_integer(), [String.t(), ...]) ::
          [MentionReply.message()]
  def messages(why, event_id, %EventSchedule{} = schedule, event_version, [_ | _] = user_ids)
      when is_map_key(@wording, why) do
    %{intro: intro, title: title} = Map.fetch!(@wording, why)

    embed = %{
      title: title,
      fields: EventCard.schedule_fields(schedule),
      footer: marker(event_version)
    }

    buttons = [
      StatusCard.dated_control(
        "Going",
        StatusCard.confirm_attendance_action(),
        event_id,
        event_version
      ),
      StatusCard.dated_control(
        "Can't make it",
        StatusCard.decline_participation_action(),
        event_id,
        event_version
      )
    ]

    MentionReply.messages(intro, embed, buttons, user_ids)
  end

  @doc """
  Whether a reschedule from the schedule `previous` to `schedule` asks to
  confirm again: only when it moves the start instant or the duration. A
  change of time zone alone keeps the moment those Going confirmed for,
  so every confirmation still holds and nobody is asked.
  """
  @spec asks_again?(moment(), moment()) :: boolean()
  def asks_again?(previous, schedule),
    do:
      DateTime.compare(previous.starts_at, schedule.starts_at) != :eq or
        previous.duration_minutes != schedule.duration_minutes

  @doc """
  The marker of the confirm request of the domain event of Event version
  `event_version`, the footer of each of its messages.
  """
  @spec marker(pos_integer()) :: String.t()
  def marker(event_version), do: "Confirm request, Event version #{event_version}"

  @doc """
  The Discord users whom the confirm request of Event version
  `event_version` asked, as `posted`, messages of the event post, holds
  it: those its messages mention, of the messages the bot posted itself
  and that carry its marker, never a member's message copying them, nor
  the request of another domain event.
  """
  @spec asked([PostMessage.t()], pos_integer()) :: MapSet.t(String.t())
  def asked(posted, event_version),
    do: MentionReply.mentioned(posted, marker(event_version))
end
