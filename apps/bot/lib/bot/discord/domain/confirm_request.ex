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

  This module writes the messages and reads back whom a posted request
  asked, in one place, so the format is never parsed anywhere else.
  """

  import Bitwise

  alias Bot.Discord.Domain.EventCard
  alias Bot.Discord.Domain.EventSchedule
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

  # A mention as `mention/1` writes it, read back by `asked/2`.
  @mention ~r/<@(\d+)>/

  # Discord's epoch, the first instant of 2015 in Unix milliseconds, and
  # how much earlier than its first claim a request may seem posted:
  # Discord stamps a message's snowflake by its own clock, the server its
  # claim by the database's. Both are kept by NTP to well under a second;
  # the minute also covers a host whose clock drifted, and costs a
  # minute of the post's chat at most, a fraction of a page.
  @discord_epoch 1_420_070_400_000
  @clock_margin_ms 60_000

  # Discord's limit on a message's text.
  @max_content 2000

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
          [message()]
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

    for mentions <- split(intro, user_ids) do
      %{content: content(intro, mentions), mentions: mentions, embed: embed, buttons: buttons}
    end
  end

  defp content(intro, user_ids), do: intro <> "\n" <> Enum.map_join(user_ids, " ", &mention/1)

  defp mention(user_id), do: "<@#{user_id}>"

  # The mentions in order, in as few messages as Discord's 2000
  # characters of text allow: each message takes mentions while its text
  # still fits. A snowflake has at most 20 digits, so a mention and its
  # space take at most 24 characters, and a message holds at least 80 of
  # them, under the 100 users Discord's allowed mentions take: the
  # characters always bind first.
  defp split(intro, user_ids) do
    user_ids
    |> Enum.chunk_while(
      [],
      fn user_id, taken ->
        if taken != [] and
             String.length(content(intro, Enum.reverse([user_id | taken]))) > @max_content,
           do: {:cont, Enum.reverse(taken), [user_id]},
           else: {:cont, [user_id | taken]}
      end,
      fn taken -> {:cont, Enum.reverse(taken), []} end
    )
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
  def asked(posted, event_version) do
    marker = marker(event_version)

    for %PostMessage{own?: true, footer: ^marker, content: content} <- posted,
        [user_id] <- Regex.scan(@mention, content, capture: :all_but_first),
        into: MapSet.new(),
        do: user_id
  end

  @doc """
  The message ID after which a confirm request first claimed at
  `first_claimed_at` (the server's answer to a resumed claim) is looked
  for in the event post: a snowflake, as a decimal string, whose time is
  a minute before it. A snowflake counts its creation time from Discord's
  epoch, so the request, posted after it was first claimed, has a greater
  ID; the minute allows for Discord's clock and the database's to
  differ.
  """
  @spec lookup_after(DateTime.t()) :: String.t()
  def lookup_after(%DateTime{} = first_claimed_at) do
    milliseconds = DateTime.to_unix(first_claimed_at, :millisecond) - @clock_margin_ms
    Integer.to_string((milliseconds - @discord_epoch) <<< 22)
  end
end
