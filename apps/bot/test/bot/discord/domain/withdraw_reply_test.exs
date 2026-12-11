defmodule Bot.Discord.Domain.WithdrawReplyTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.WithdrawReply

  # The tab offers Withdraw until the event took place or was cancelled,
  # but a tab drawn before can still be clicked.
  test "says an event that took place or was cancelled takes no more withdrawals" do
    expected = "This event took place or was cancelled: it takes no more withdrawals."

    assert WithdrawReply.no_longer_open() == expected
  end

  # A member who declined on the status card since the tab was drawn is off
  # the roster: Refresh shows them where they stand.
  test "says the member is not on the roster, so has nothing to withdraw from, and to click Refresh" do
    expected =
      "You are not on this event's roster, so there is nothing to withdraw from. " <>
        "Click Refresh to see where you stand."

    assert WithdrawReply.not_on_roster() == expected
  end

  # A withdrawal that timed out may still have been recorded, so the
  # message cannot say it was not; a repeat withdrawal records nothing
  # more.
  test "says it could not withdraw the member and that clicking Withdraw again is safe" do
    expected = "Janus could not withdraw you from this event. Clicking Withdraw again is safe."

    assert WithdrawReply.not_confirmed() == expected
  end

  # A refusal (a wrong API token, a Person gone, a conflict this bot does
  # not know) does not pass with time, so the message promises no retry.
  test "says it could not record that the member withdrew and to ask whoever runs the bot" do
    expected =
      "Janus could not record that you withdrew. Ask whoever runs the bot to check its log."

    assert WithdrawReply.not_recorded() == expected
  end

  # The withdrawal is recorded and the tab, left as it was, is out of date.
  test "says the member withdrew, that the tab could not be redrawn, and to click Refresh" do
    expected =
      "You withdrew from this event, but this tab could not be redrawn. " <>
        "Click Refresh to see where you stand."

    assert WithdrawReply.withdrawn_tab_not_redrawn() == expected
  end
end
