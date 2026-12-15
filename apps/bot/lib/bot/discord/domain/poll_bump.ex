defmodule Bot.Discord.Domain.PollBump do
  @moduledoc """
  The bump: the reminder the bot posts in the event post while a date poll
  is open, for the participants on the roster who have no ballot yet. The
  post is public, so it names people and not what they have to do: it says
  the poll is still open, mentions them, gives the poll's deadline as the
  status card does, and offers the status card's Vote, which opens the
  clicker's own Dates tab.

  Its messages are those of a `Bot.Discord.Domain.MentionReply`. Its
  footer, the bump's marker, names the Event version of the
  `DatePollBumpDue` it is for, which identifies exactly one domain event of
  the Event, so a replay of that domain event finds the bump already
  posted, and never another day's.
  """

  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.EventCard
  alias Bot.Discord.Domain.MentionReply
  alias Bot.Discord.Domain.StatusCard

  @intro "The date poll is still open."
  @title "Date poll"
  # How long after the server recorded a bump it may still be posted.
  @post_within_s 60 * 60

  @doc """
  The messages that bump the open poll `poll` of the event `event_id` for
  the Discord users `user_ids`, for the domain event of Event version
  `event_version`.
  """
  @spec messages(String.t(), DatePoll.t(), pos_integer(), [String.t(), ...]) ::
          [MentionReply.message()]
  def messages(event_id, %DatePoll{} = poll, event_version, [_ | _] = user_ids) do
    embed = %{
      title: @title,
      fields: [EventCard.deadline_field(poll)],
      footer: marker(event_version)
    }

    MentionReply.messages(@intro, embed, [StatusCard.vote_control(event_id)], user_ids)
  end

  @doc """
  Whether a bump recorded at `recorded_at` is too late to post at `now`:
  more than an hour has passed, so the next one may be close.
  """
  @spec too_late?(DateTime.t(), DateTime.t()) :: boolean()
  def too_late?(%DateTime{} = recorded_at, %DateTime{} = now),
    do: DateTime.after?(now, DateTime.add(recorded_at, @post_within_s, :second))

  @doc """
  The marker of the bump of the domain event of Event version
  `event_version`, the footer of each of its messages.
  """
  @spec marker(pos_integer()) :: String.t()
  def marker(event_version), do: "Bump, Event version #{event_version}"
end
