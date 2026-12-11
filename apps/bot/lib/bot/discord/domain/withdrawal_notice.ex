defmodule Bot.Discord.Domain.WithdrawalNotice do
  @moduledoc """
  The notice the bot posts in an event's forum post when a participant
  withdrew from the event (`ParticipantWithdrew`), so the organizers know
  they dropped out. Notifications go by mentions in the event post first:
  direct messages are opt-in, and nobody has opted in, since notification
  preferences do not exist yet.

  A mention notifies only in a message's text, and only the users the
  message resolves: inside an embed it notifies nobody. So the text
  mentions each organizer who has a Discord account, the message
  resolving those mentions alone, and an embed says the participant
  withdrew, naming them by a mention there, which notifies nobody, or by
  their display name when they have no Discord account. The embed's
  footer is the notice marker, `Withdrawal <envelope_id>`, which names the
  domain event the notice is for, so a replay of it finds the notice
  posted already rather than post it twice.
  """

  alias Bot.Discord.Domain.EventCard
  alias Bot.Discord.Domain.EventOrganizer

  @typedoc """
  How the participant is named: their Discord user ID, nil for a Person
  with no Discord account, and their display name.
  """
  @type participant :: %{discord_user_id: String.t() | nil, display_name: String.t()}

  @typedoc """
  A notice: its text, the Discord users, by Discord user ID, whose
  mention in it resolves, and its embed.
  """
  @type t :: %{
          content: String.t(),
          mentions: [String.t()],
          embed: %{description: String.t(), footer: String.t()}
        }

  @doc """
  The notice that `participant`, the Person `participant_id`, withdrew,
  for the event's `organizers` but the participant, an organizer who
  withdrew knowing it already, from the domain event `envelope_id`, and
  the PersonIds of the organizers it cannot tell: those with no Discord
  account (a web-only Person), whom only email, not built yet, would
  reach. With no organizer left to mention there is no notice: one would
  notify nobody, and only add a line to the post.
  """
  @spec notice([EventOrganizer.t()], String.t(), participant(), String.t()) ::
          {:ok, t(), [String.t()]} | {:nobody_to_mention, [String.t()]}
  def notice(organizers, participant_id, participant, envelope_id) do
    {mentionable, unmentionable} =
      organizers
      |> Enum.reject(&(&1.person_id == participant_id))
      |> Enum.split_with(& &1.discord_user_id)

    unmentionable_ids = Enum.map(unmentionable, & &1.person_id)

    case Enum.map(mentionable, & &1.discord_user_id) do
      [] -> {:nobody_to_mention, unmentionable_ids}
      mentions -> {:ok, drawn(mentions, participant, envelope_id), unmentionable_ids}
    end
  end

  defp drawn(mentions, participant, envelope_id) do
    %{
      content: Enum.map_join(mentions, " ", &"<@#{&1}>"),
      mentions: mentions,
      embed: %{
        description:
          "#{EventCard.person(participant.discord_user_id, participant.display_name)} " <>
            "withdrew from this event.",
        footer: marker(envelope_id)
      }
    }
  end

  # The notice marker: the embed's footer, naming the domain event.
  defp marker(envelope_id), do: "Withdrawal #{envelope_id}"

  # Discord's clock and the server's may differ: a message that seems
  # posted up to this long, in milliseconds, before the domain event can
  # still be its notice, as a post that seems created before its event can
  # still be its post.
  @clock_skew 60_000

  # The first millisecond of 2015, in Unix milliseconds, from which a
  # Discord snowflake counts its creation time.
  @discord_epoch 1_420_070_400_000

  @doc """
  The snowflake after which the notice of the domain event `envelope_id`
  is looked for, as Discord's `after` takes it: that of a minute before
  the domain event was recorded. The envelope ID is a UUIDv7, whose first
  48 bits are that instant, and a snowflake carries its creation time, so
  a notice posted for it comes after; the minute allows for Discord's
  clock running behind the server's.
  """
  @spec search_from(String.t()) :: String.t()
  def search_from(envelope_id) do
    <<high::binary-size(8), "-", low::binary-size(4), _rest::binary>> = envelope_id
    recorded_at = String.to_integer(high <> low, 16)
    Integer.to_string(Bitwise.bsl(max(recorded_at - @clock_skew - @discord_epoch, 0), 22))
  end

  @doc """
  Whether the message `message_id` was created more than `milliseconds`
  after the message `notice_id`, by the creation time each snowflake
  carries, both on Discord's clock.
  """
  @spec created_later?(String.t(), String.t(), non_neg_integer()) :: boolean()
  def created_later?(message_id, notice_id, milliseconds),
    do: created_at(message_id) - created_at(notice_id) > milliseconds

  defp created_at(snowflake), do: Bitwise.bsr(String.to_integer(snowflake), 22)

  @typedoc """
  What the bot reads of a message of the post to find a notice: its ID,
  its author's Discord user ID, and the footer of its embed, nil for a
  message with none.
  """
  @type posted_message :: %{id: String.t(), author_id: String.t(), footer: String.t() | nil}

  @doc """
  Whether `message` is the notice of the domain event `envelope_id`: the
  bot, `bot_user_id`, posted it, and its embed carries the marker. Anyone
  can type the marker's words in a message of their own.
  """
  @spec posted?(posted_message(), String.t(), String.t()) :: boolean()
  def posted?(%{author_id: author_id, footer: footer}, bot_user_id, envelope_id),
    do: author_id == bot_user_id and footer == marker(envelope_id)
end
