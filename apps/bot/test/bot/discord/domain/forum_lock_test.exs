defmodule Bot.Discord.Domain.ForumLockTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import Bitwise

  alias Bot.Discord.Domain.Forum
  alias Bot.Discord.Domain.ForumLock
  alias Bot.Discord.Domain.PermissionOverwrite

  @guild_id "1100000000000000001"
  @bot_user_id "1578564390074974320"

  describe "the @everyone overwrite" do
    test "denies Send Messages on a forum that has none, allowing nothing" do
      forum = forum(permission_overwrites: [])

      expected = %PermissionOverwrite{
        id: @guild_id,
        type: :role,
        allow: 0,
        deny: ForumLock.send_messages()
      }

      assert ForumLock.everyone_overwrite(forum) == expected
    end
  end

  defp forum(fields) do
    struct!(
      %Forum{
        id: "1578694137836732426",
        guild_id: @guild_id,
        permission_overwrites: [],
        available_tags: [],
        flags: 0
      },
      fields
    )
  end
end
