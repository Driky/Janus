defmodule Bot.Discord.Domain.ForumSetupTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.ForumSetup

  @forum_id "1578694137836732426"

  test "replies that the picked forum is where the bot posts events, locked" do
    expected_reply =
      "<#1578694137836732426> is now the forum where I post events. It is locked: only I " <>
        "create posts and set tags; members can still reply, react and follow posts."

    assert ForumSetup.reply({:locked, @forum_id}) == expected_reply
  end
end
