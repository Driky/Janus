defmodule Bot.Discord.Infrastructure.ForumChannelsTest do
  use ExUnit.Case, async: true

  import Mox

  alias Bot.Discord.Domain.Forum
  alias Bot.Discord.Domain.ForumTag
  alias Bot.Discord.Domain.PermissionOverwrite
  alias Bot.Discord.Infrastructure.ForumChannels

  setup :verify_on_exit!

  @forum_id "1578694137836732426"
  @guild_id "1100000000000000001"

  describe "fetch_forum" do
    # GET /channels/{id} as Discord answers it, decoded with string keys:
    # permissions as strings, an overwrite's type as 0 (role) or 1 (member).
    test "reads the forum's overwrites, tags and flags from Discord's answer" do
      channel = %{
        "id" => @forum_id,
        "type" => 15,
        "guild_id" => @guild_id,
        "name" => "events",
        "flags" => 2,
        "permission_overwrites" => [
          %{"id" => @guild_id, "type" => 0, "allow" => "0", "deny" => "1024"},
          %{"id" => "1578564390074974320", "type" => 1, "allow" => "2048", "deny" => "0"}
        ],
        "available_tags" => [
          %{
            "id" => "1578694137836730001",
            "name" => "Ideas",
            "moderated" => false,
            "emoji_id" => nil,
            "emoji_name" => "💡"
          }
        ]
      }

      expected = %Forum{
        id: @forum_id,
        guild_id: @guild_id,
        flags: 2,
        permission_overwrites: [
          %PermissionOverwrite{id: @guild_id, type: :role, allow: 0, deny: 1024},
          %PermissionOverwrite{id: "1578564390074974320", type: :member, allow: 2048, deny: 0}
        ],
        available_tags: [
          %ForumTag{
            id: "1578694137836730001",
            name: "Ideas",
            moderated: false,
            emoji_id: nil,
            emoji_name: "💡"
          }
        ]
      }

      expect(Bot.DiscordApiMock, :fetch_channel, fn 1_578_694_137_836_732_426 ->
        {:ok, channel}
      end)

      assert ForumChannels.fetch_forum(@forum_id) == {:ok, expected}
    end
  end
end
