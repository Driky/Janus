defmodule Bot.Discord.Application.DrawEventPostTest do
  use ExUnit.Case, async: true

  import Mox

  alias Bot.Discord.Application.DrawEventPost
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.EventOrganizer
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.Forum
  alias Bot.Discord.Domain.ForumPost
  alias Bot.Discord.Domain.ForumTag
  alias Bot.Discord.Domain.StatusCard

  setup :verify_on_exit!

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @guild_id "1100000000000000001"
  @forum_id "1578694137836732426"
  @bot_user_id "1578564390074974320"
  @scheduled_tag_id "1578694137836731003"
  @post_id "1578694137836750001"

  @ports %{
    server: Bot.ServerMock,
    forums: Bot.ForumsMock,
    posts: Bot.ForumPostsMock,
    retry_delay: 0
  }

  # A draft, or an event no longer there: a reader acting for no Person
  # sees neither, and there is no post to draw.
  test "draws nothing for an event the server does not show a reader acting for no Person" do
    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:error, :not_found} end)

    assert DrawEventPost.run(@ports, @event_id) == {:ok, :not_published}
  end

  # No post recorded, and none of the bot's in the forum carries the
  # event's post marker: the post is created in the forum fixed at
  # publish, titled and tagged, its status card first, then recorded.
  test "creates the post of a published event that has none, with its title, tag and status card, and records it" do
    published = event()

    expected_create =
      {:create, @forum_id, StatusCard.post_title(published), [@scheduled_tag_id],
       %{embed: StatusCard.card(published)}}

    test_pid = self()

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, published} end)
    expect(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    expect(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    expect(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    expect(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)

    expect(Bot.ForumPostsMock, :create_post, fn forum_id, title, tag_ids, message ->
      send(test_pid, {:create, forum_id, title, tag_ids, message})
      {:ok, @post_id}
    end)

    expect(Bot.ServerMock, :record_forum_post, fn @event_id, @post_id ->
      {:ok,
       %{published | forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}}}
    end)

    assert DrawEventPost.run(@ports, @event_id) == {:ok, :drawn}
    assert_received ^expected_create
  end

  defp event(changes \\ %{}) do
    struct!(
      %Event{
        event_id: @event_id,
        title: "Picnic by the lake",
        description: "Bring something to share.",
        status: "scheduled",
        schedule: %EventSchedule{
          starts_at: ~U[2026-12-12 18:00:00Z],
          ends_at: ~U[2026-12-12 21:00:00Z],
          time_zone: "Europe/Paris",
          duration_minutes: 180
        },
        discord_server_id: @guild_id,
        forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: nil},
        organizers: [
          %EventOrganizer{
            person_id: "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f",
            display_name: "Ada",
            discord_user_id: "80351110224678912"
          }
        ]
      },
      changes
    )
  end

  defp forum do
    %Forum{
      id: @forum_id,
      guild_id: @guild_id,
      permission_overwrites: [],
      available_tags: [
        %ForumTag{
          id: @scheduled_tag_id,
          name: "Scheduled",
          moderated: true,
          emoji_id: nil,
          emoji_name: nil
        }
      ],
      flags: 16
    }
  end
end
