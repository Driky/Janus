defmodule Bot.Discord.Infrastructure.ForumThreadsTest do
  use ExUnit.Case, async: true

  import Mox

  alias Bot.Discord.Domain.ForumPost
  alias Bot.Discord.Infrastructure.ForumThreads

  setup :verify_on_exit!

  @guild_id "1100000000000000001"
  @forum_id "1578694137836732426"
  @bot_user_id "1578564390074974320"
  @start_here_tag_id "1578694137836731007"
  @post_id "1578694137836750001"

  describe "list_open_posts" do
    # GET /guilds/{id}/threads/active lists the active threads of the
    # whole guild, as Discord answers it, decoded with string keys.
    test "reads the forum's posts among the guild's active threads, leaving out other channels' threads" do
      ours = %{
        "id" => @post_id,
        "parent_id" => @forum_id,
        "owner_id" => @bot_user_id,
        "name" => "Start here",
        "flags" => 2,
        "applied_tags" => [@start_here_tag_id],
        "thread_metadata" => %{"archived" => false, "locked" => true}
      }

      elsewhere = %{ours | "id" => "1578694137836750009", "parent_id" => "1578694137836799999"}

      # Discord marks a thread's flags and tags optional: one it leaves out
      # has none.
      bare = %{
        "id" => "1578694137836750002",
        "parent_id" => @forum_id,
        "owner_id" => "80351110224678912",
        "name" => "Questions",
        "thread_metadata" => %{"archived" => false, "locked" => false}
      }

      expected = [
        %ForumPost{
          id: @post_id,
          owner_id: @bot_user_id,
          name: "Start here",
          applied_tag_ids: [@start_here_tag_id],
          flags: 2,
          archived?: false,
          locked?: true
        },
        %ForumPost{
          id: "1578694137836750002",
          owner_id: "80351110224678912",
          name: "Questions",
          applied_tag_ids: [],
          flags: 0,
          archived?: false,
          locked?: false
        }
      ]

      expect(Bot.DiscordApiMock, :list_active_guild_threads, fn 1_100_000_000_000_000_001 ->
        {:ok, %{"threads" => [ours, elsewhere, bare], "members" => []}}
      end)

      assert ForumThreads.list_open_posts(@guild_id, @forum_id) == {:ok, expected}
    end
  end
end
