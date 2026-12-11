defmodule Bot.Discord.Domain.DraftEventReplyTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DraftEventReply

  # Each says what happened and what to do; none repeats what the member
  # typed but the server's own words on a refused start.
  for {outcome, expected} <- [
        {:person_unresolved,
         "Your event was not drafted: the bot could not find out who you are, as the server " <>
           "did not answer. Try again in a moment."},
        {:missing_start,
         "Your event was not drafted: a duration needs a start, such as 2027-03-14 19:30. " <>
           "Leave both the start and the duration empty for a call for interest, with no date " <>
           "yet. Try again."},
        {:invalid_start,
         "Your event was not drafted: write the start as YYYY-MM-DD HH:MM on a 24-hour clock, " <>
           "such as 2027-03-14 19:30. Try again."},
        {:invalid_duration,
         "Your event was not drafted: write the duration in days, hours and minutes, such as " <>
           "2h30, 90m or 1d, from 1 minute to 30 days. Try again."},
        {:missing_duration,
         "Your event was not drafted: a start needs a duration, such as 2h30, 90m or 1d. " <>
           "Leave both the start and the duration empty for a call for interest, with no " <>
           "date yet. Try again."},
        {:missing_time_zone,
         "Your event was not drafted: a start needs a time zone, an IANA name such as " <>
           "Europe/Paris. Leave both the start and the duration empty for a call for " <>
           "interest, with no date yet. Try again."},
        {:missing_duration_and_time_zone,
         "Your event was not drafted: a start needs a duration, such as 2h30, and a time " <>
           "zone, an IANA name such as Europe/Paris. Leave both the start and the duration " <>
           "empty for a call for interest, with no date yet. Try again."},
        {:unavailable,
         "Your event was not drafted: the server could not be reached or failed. Try again in " <>
           "a moment."},
        {:no_forum_channel,
         "Your event was not drafted: this Discord server has no forum for events yet. " <>
           "A Discord server admin must run /setup first, then you can try again."},
        {:blank_title,
         "Your event was not drafted: its title is only spaces. Try again with a title."},
        {:unknown_time_zone,
         "Your event was not drafted: the server does not know that time zone. Use an IANA " <>
           "name, such as Europe/Paris or America/New_York. Try again."},
        {{:refused_start, "the start is in the past"},
         "Your event was not drafted: the start is in the past. Try again."},
        {:rejected,
         "Your event was not drafted: the server refused it. Ask whoever runs the bot, whose " <>
           "log says why."},
        {:crashed,
         "Your event was not drafted: something went wrong in the bot. Try again, and if it " <>
           "happens again, ask whoever runs the bot."}
      ] do
    test "answers #{inspect(outcome)} with what happened and what to do" do
      assert DraftEventReply.failure(unquote(Macro.escape(outcome))) == unquote(expected)
    end
  end

  # Said before any form opens, in a Discord server where the server
  # drafts nothing yet: nothing was typed, so nothing is lost.
  test "says events cannot be drafted in a Discord server with no forum channel, and who must run /setup" do
    expected =
      "Events cannot be drafted in this Discord server yet: it has no forum for events. " <>
        "A Discord server admin must run /setup first."

    assert DraftEventReply.no_forum_channel() == expected
  end

  # The server drafted the event and only drawing its card failed, so the
  # member is told it exists and warned off drafting it a second time.
  test "says the event was drafted though its setup card could not be shown" do
    expected =
      "Your event was drafted, but something went wrong in the bot while showing its " <>
        "setup card. Do not draft it again: ask whoever runs the bot, whose log names the event."

    assert DraftEventReply.card_not_shown() == expected
  end

  # Discord cannot open a form in answer to a form: the button opens the
  # form submitted again, through the action of the button that opened it,
  # the button of its mode, not the choice. A Draft again form's is the
  # Draft again button of its draft, whatever its mode, which reads the
  # draft again to prefill it.
  for {form, custom_id, expected_try_again} <- [
        {"New event", "draft_event", "draft_event"},
        {"Call for interest", "draft_call_for_interest", "draft_call_for_interest"},
        {"Draft again", "draft_again:0193f1a2-0000-7def-8123-456789abcdef",
         "draft_again:0193f1a2-0000-7def-8123-456789abcdef"},
        {"Call for interest Draft again",
         "draft_again_call_for_interest:0193f1a2-0000-7def-8123-456789abcdef",
         "draft_again:0193f1a2-0000-7def-8123-456789abcdef"}
      ] do
    test "offers under a #{form} form's failure a Try again button that opens it again, #{expected_try_again}" do
      {:ok, form_id} = ButtonId.decode(unquote(custom_id))
      expected_controls = [{"Try again", unquote(expected_try_again)}]

      controls =
        for control <- DraftEventReply.controls(form_id),
            do: {control.label, ButtonId.encode(control.button_id)}

      assert controls == expected_controls
    end
  end
end
