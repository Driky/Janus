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

  # Email does not exist yet, so an organizer with no Discord account (a
  # web-only Person) cannot be told: they are left out of the mentions and
  # given back by PersonId, for the caller to log.
  test "leaves out an organizer with no Discord account, giving their PersonId back" do
    web_only_id = "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e12"

    organizers = [
      organizer(web_only_id, nil),
      organizer("01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10", "80351110224678913")
    ]

    participant = %{discord_user_id: "80351110224678912", display_name: "Ada"}
    expected = {"<@80351110224678913>", ["80351110224678913"], [web_only_id]}

    {:ok, notice, unmentionable} =
      WithdrawalNotice.notice(organizers, @participant_id, participant, @envelope_id)

    assert {notice.content, notice.mentions, unmentionable} == expected
  end

  # An organizer who withdrew knows it: they are not told of their own
  # withdrawal.
  test "leaves out the organizer who is the participant who withdrew" do
    organizers = [
      organizer(@participant_id, "80351110224678912"),
      organizer("01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10", "80351110224678913")
    ]

    participant = %{discord_user_id: "80351110224678912", display_name: "Ada"}
    expected = {"<@80351110224678913>", ["80351110224678913"], []}

    {:ok, notice, unmentionable} =
      WithdrawalNotice.notice(organizers, @participant_id, participant, @envelope_id)

    assert {notice.content, notice.mentions, unmentionable} == expected
  end

  # A notice that mentions nobody would notify nobody, and only add a line
  # to the post: there is none to post when the only organizer withdrew,
  # or none left can be mentioned.
  test "gives no notice when no organizer is left to mention, giving back those with no Discord account" do
    web_only_id = "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e12"
    organizers = [organizer(@participant_id, "80351110224678912"), organizer(web_only_id, nil)]
    participant = %{discord_user_id: "80351110224678912", display_name: "Ada"}

    result = WithdrawalNotice.notice(organizers, @participant_id, participant, @envelope_id)

    assert result == {:nobody_to_mention, [web_only_id]}
  end

  # A web-only Person has no Discord account to mention.
  test "names a participant with no Discord account by their display name" do
    organizers = [organizer("01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10", "80351110224678913")]
    participant = %{discord_user_id: nil, display_name: "Bea"}
    expected_description = "Bea withdrew from this event."

    {:ok, notice, _unmentionable} =
      WithdrawalNotice.notice(organizers, @participant_id, participant, @envelope_id)

    assert notice.embed.description == expected_description
  end

  # The envelope ID is a UUIDv7, whose first 48 bits are when the domain
  # event was recorded (here 1734925777724, in Unix milliseconds), and a
  # Discord snowflake carries its creation time: a notice posted for it was
  # posted after it, by Discord's clock, which may be up to a minute behind
  # the server's, as a post's lookup allows. The snowflake of that instant
  # is (ms - 60000 - Discord's epoch, 1420070400000) shifted left by 22.
  test "looks for the notice among the messages posted since a minute before the domain event" do
    expected_snowflake = "1320598918551044096"

    assert WithdrawalNotice.search_from(@envelope_id) == expected_snowflake
  end

  # Only the bot's own message with this domain event's marker is its
  # notice: anyone can type the footer's words in a message of their own,
  # and another domain event's notice is for another withdrawal.
  for {label, message, expected} <- [
        {"the bot's message marked with the envelope ID",
         %{id: "1", author_id: "900", footer: "Withdrawal 0193f1a2-7b3c-7def-8123-456789abcd01"},
         true},
        {"a member's message with the same footer",
         %{id: "1", author_id: "901", footer: "Withdrawal 0193f1a2-7b3c-7def-8123-456789abcd01"},
         false},
        {"the bot's notice of another domain event",
         %{id: "1", author_id: "900", footer: "Withdrawal 0193f1a2-7b3c-7def-8123-456789abcd02"},
         false},
        {"the bot's message with no footer", %{id: "1", author_id: "900", footer: nil}, false}
      ] do
    test "takes #{label} as the notice: #{expected}" do
      bot_user_id = "900"
      message = unquote(Macro.escape(message))

      assert WithdrawalNotice.posted?(message, bot_user_id, @envelope_id) == unquote(expected)
    end
  end

  defp organizer(person_id, discord_user_id),
    do: %EventOrganizer{
      person_id: person_id,
      display_name: "Org",
      discord_user_id: discord_user_id
    }
end
