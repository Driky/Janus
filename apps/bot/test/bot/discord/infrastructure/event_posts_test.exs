defmodule Bot.Discord.Infrastructure.EventPostsTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog
  import Mox

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Infrastructure.EventPosts

  setup :verify_on_exit!

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @forum_id "1578694137836732426"
  @post_id "1578694137836750001"

  # Nothing more can be done for a post a moderator deleted: the reference
  # is first writer wins. The log says so, naming the event and the post.
  test "logs a warning naming the event and the post when the post recorded is gone from Discord" do
    published = %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "",
      status: "scheduled",
      schedule: nil,
      discord_server_id: "1100000000000000001",
      forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}
    }

    expected_line =
      "[warning] The forum post #{@post_id} of event #{@event_id} is gone from Discord"

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, published} end)
    expect(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:error, :unknown_channel} end)

    {result, log} = with_log(fn -> EventPosts.draw(@event_id) end)

    assert {result, log =~ expected_line} == {:ok, true}
  end
end
