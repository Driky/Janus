defmodule Bot.Discord.Domain.WithdrawalNoticeTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.EventOrganizer
  alias Bot.Discord.Domain.WithdrawalNotice

  @envelope_id "0193f1a2-7b3c-7def-8123-456789abcd01"
  @participant_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"

  # A mention notifies only in the message's text, and only the users it
  # resolves: inside an embed it notifies nobody. So the text mentions the
  # organizers, resolving them alone, and the embed names the participant,
  # whom nobody is notified of; its footer marks the notice of this one
  # domain event, which a replay finds rather than post it twice.
  test "mentions each organizer in its text, resolving them alone, and names the participant in an embed marked with the envelope ID" do
    organizers = [
      organizer("01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10", "80351110224678913"),
      organizer("01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e11", "80351110224678914")
    ]

    participant = %{discord_user_id: "80351110224678912", display_name: "Ada"}

    expected_notice = %{
      content: "<@80351110224678913> <@80351110224678914>",
      mentions: ["80351110224678913", "80351110224678914"],
      embed: %{
        description: "<@80351110224678912> withdrew from this event.",
        footer: "Withdrawal #{@envelope_id}"
      }
    }

    result = WithdrawalNotice.notice(organizers, @participant_id, participant, @envelope_id)

    assert result == {:ok, expected_notice, []}
  end

  defp organizer(person_id, discord_user_id),
    do: %EventOrganizer{
      person_id: person_id,
      display_name: "Org",
      discord_user_id: discord_user_id
    }
end
