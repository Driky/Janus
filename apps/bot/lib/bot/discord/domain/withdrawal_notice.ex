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
  reach.
  """
  @spec notice([EventOrganizer.t()], String.t(), participant(), String.t()) ::
          {:ok, t(), [String.t()]}
  def notice(organizers, participant_id, participant, envelope_id) do
    {mentionable, unmentionable} =
      organizers
      |> Enum.reject(&(&1.person_id == participant_id))
      |> Enum.split_with(& &1.discord_user_id)

    mentions = Enum.map(mentionable, & &1.discord_user_id)

    notice = %{
      content: Enum.map_join(mentions, " ", &"<@#{&1}>"),
      mentions: mentions,
      embed: %{
        description:
          "#{EventCard.person(participant.discord_user_id, participant.display_name)} " <>
            "withdrew from this event.",
        footer: "Withdrawal #{envelope_id}"
      }
    }

    {:ok, notice, Enum.map(unmentionable, & &1.person_id)}
  end
end
