defmodule Bot.Discord.Application.SetUpForumTest do
  use ExUnit.Case, async: true

  import Mox

  alias Bot.Discord.Application.SetUpForum

  setup :verify_on_exit!

  @guild_id "1100000000000000001"
  @forum_id "1578694137836732426"

  # Discord's channel types for a text channel and a forum.
  @text_channel 0

  # Neither mock expects a call, so touching Discord or the server fails
  # the test. Discord offers only forums in the option, but an older client
  # or a crafted request can send another channel.
  test "refuses a picked channel that is not a forum, touching nothing" do
    request = %{guild_id: @guild_id, channel_id: @forum_id, channel_type: @text_channel}

    assert SetUpForum.run(Bot.ForumsMock, Bot.ServerMock, request) == {:not_a_forum, @forum_id}
  end
end
