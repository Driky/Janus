defmodule Bot.Discord.Domain.DeclineReplyTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.AttendanceReply
  alias Bot.Discord.Domain.DeclineReply
  alias Bot.Discord.Domain.EventSchedule

  # A participant who declined comes back the way anyone joins, with
  # Interested, which the card offers beside Can't make it.
  test "says the member is marked as not coming and can click Interested to come back" do
    expected =
      "You are marked as not coming to this event. " <>
        "If you can make it after all, click Interested."

    assert DeclineReply.declined() == expected
  end

  # The card offers Can't make it until the event took place or was
  # cancelled, but a card drawn before can still be clicked.
  test "says an event that took place or was cancelled takes no more answers" do
    expected = "This event took place or was cancelled: it takes no more answers."

    assert DeclineReply.no_longer_open() == expected
  end

  # A participant who withdrew comes back with Interested, which the card
  # offers beside Can't make it, not by declining.
  test "says the member withdrew and can click Interested to come back" do
    expected = "You withdrew from this event. If you want to come back, click Interested."

    assert DeclineReply.withdrawn() == expected
  end

  # A decline that timed out may still have been recorded, so the reply
  # cannot say it was not; a repeat decline records nothing more.
  test "says it could not mark the member as not coming and that clicking Can't make it again is safe" do
    expected = "Janus could not mark you as not coming. Clicking Can't make it again is safe."

    assert DeclineReply.not_confirmed() == expected
  end

  # A refusal (a wrong API token, a Person gone, a conflict this bot does
  # not know) does not pass with time, so the reply promises no retry.
  test "says it could not record that the member can't make it and to ask whoever runs the bot" do
    expected =
      "Janus could not record that you can't make it. Ask whoever runs the bot to check its log."

    assert DeclineReply.not_recorded() == expected
  end

  # Both answers a request or a status card offers are refused alike once
  # the date changed since it was drawn, and the reply sends the member
  # back to both buttons: one wording for either click.
  test "says the date changed as a Going drawn for another date is told" do
    schedule = %EventSchedule{
      starts_at: ~U[2026-12-19 18:00:00Z],
      ends_at: ~U[2026-12-19 21:00:00Z],
      time_zone: "Europe/Paris",
      duration_minutes: 180,
      tentative: false
    }

    assert DeclineReply.date_changed(schedule) == AttendanceReply.date_changed(schedule)
  end
end
