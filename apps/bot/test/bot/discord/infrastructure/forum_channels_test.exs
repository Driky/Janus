defmodule Bot.Discord.Infrastructure.ForumChannelsTest do
  use ExUnit.Case, async: true

  import Mox

  alias Bot.Discord.Domain.Forum
  alias Bot.Discord.Domain.ForumTag
  alias Bot.Discord.Domain.PermissionOverwrite
  alias Bot.Discord.Infrastructure.ForumChannels
  alias Nostrum.Error.ApiError

  setup :set_mox_private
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

    # Discord's channel object marks the flags, the overwrites and the tags
    # optional. Read as missing, they would crash the setup halfway, after
    # some of the forum is already locked.
    test "reads a forum whose answer leaves out its flags, overwrites and tags as having none" do
      channel = %{"id" => @forum_id, "type" => 15, "guild_id" => @guild_id, "name" => "events"}

      expected = %Forum{
        id: @forum_id,
        guild_id: @guild_id,
        flags: 0,
        permission_overwrites: [],
        available_tags: []
      }

      stub(Bot.DiscordApiMock, :fetch_channel, fn _channel_id -> {:ok, channel} end)

      assert ForumChannels.fetch_forum(@forum_id) == {:ok, expected}
    end
  end

  # Discord's codes for a channel the bot cannot see (50001) and for a
  # permission it lacks (50013) become refusals a Discord server admin can act
  # on; anything else comes back as it is, for the log.
  for {label, error, expected_refusal} <- [
        {"Missing Access",
         %ApiError{status_code: 403, response: %{code: 50_001, message: "Missing Access"}},
         :missing_access},
        {"Missing Permissions",
         %ApiError{status_code: 403, response: %{code: 50_013, message: "Missing Permissions"}},
         :missing_permissions},
        {"another error",
         %ApiError{status_code: 400, response: %{code: 50_035, message: "Invalid Form Body"}},
         %ApiError{status_code: 400, response: %{code: 50_035, message: "Invalid Form Body"}}}
      ] do
    test "fetch_forum reports Discord's #{label} as its refusal" do
      error = unquote(Macro.escape(error))
      expected = {:error, unquote(Macro.escape(expected_refusal))}

      stub(Bot.DiscordApiMock, :fetch_channel, fn _channel_id -> {:error, error} end)

      assert ForumChannels.fetch_forum(@forum_id) == expected
    end
  end

  # Edit Channel Permissions writes one overwrite and leaves the forum's
  # others alone. Discord takes the type as 0 (role) or 1 (member), and
  # permission bits as strings, since they outgrow 32 bits.
  test "put_overwrite writes the one overwrite with Discord's type and bits as strings" do
    overwrite = %PermissionOverwrite{
      id: "1578564390074974320",
      type: :member,
      allow: 292_057_795_584,
      deny: 1024
    }

    expected_body = %{type: 1, allow: "292057795584", deny: "1024"}

    expect(Bot.DiscordApiMock, :edit_channel_permissions, fn
      1_578_694_137_836_732_426, 1_578_564_390_074_974_320, ^expected_body -> {:ok}
    end)

    assert ForumChannels.put_overwrite(@forum_id, overwrite) == :ok
  end

  # Discord replaces the forum's tags with the list: a tag sent with its ID
  # keeps it, so posts keep it, and one sent without is created.
  test "set_tags sends every tag, with its ID when it has one" do
    tags = [
      %ForumTag{
        id: "1578694137836730001",
        name: "Ideas",
        moderated: true,
        emoji_id: nil,
        emoji_name: "💡"
      },
      %ForumTag{id: nil, name: "Scheduled", moderated: true, emoji_id: nil, emoji_name: nil}
    ]

    expected_changes = %{
      available_tags: [
        %{
          id: "1578694137836730001",
          name: "Ideas",
          moderated: true,
          emoji_id: nil,
          emoji_name: "💡"
        },
        %{name: "Scheduled", moderated: true, emoji_id: nil, emoji_name: nil}
      ]
    }

    expect(Bot.DiscordApiMock, :modify_channel, fn
      1_578_694_137_836_732_426, ^expected_changes -> {:ok, %{}}
    end)

    assert ForumChannels.set_tags(@forum_id, tags) == :ok
  end

  test "set_flags sends the forum's flags" do
    flags = 18
    expected_changes = %{flags: flags}

    expect(Bot.DiscordApiMock, :modify_channel, fn
      1_578_694_137_836_732_426, ^expected_changes -> {:ok, %{}}
    end)

    assert ForumChannels.set_flags(@forum_id, flags) == :ok
  end

  # Writing an overwrite takes Manage Roles, editing the forum Manage
  # Channels: Discord refuses each with Missing Permissions without them.
  for {label, write} <- [
        {"put_overwrite",
         quote(
           do:
             ForumChannels.put_overwrite(@forum_id, %PermissionOverwrite{
               id: @guild_id,
               type: :role,
               allow: 0,
               deny: 2048
             })
         )},
        {"set_tags", quote(do: ForumChannels.set_tags(@forum_id, []))},
        {"set_flags", quote(do: ForumChannels.set_flags(@forum_id, 16))}
      ] do
    test "#{label} reports Discord's refusal as one a Discord server admin can act on" do
      error = %ApiError{
        status_code: 403,
        response: %{code: 50_013, message: "Missing Permissions"}
      }

      expected = {:error, :missing_permissions}

      stub(Bot.DiscordApiMock, :edit_channel_permissions, fn _channel, _id, _info ->
        {:error, error}
      end)

      stub(Bot.DiscordApiMock, :modify_channel, fn _channel, _changes -> {:error, error} end)

      assert unquote(write) == expected
    end
  end

  # Nostrum keeps the bot's user from READY, which comes before any
  # interaction; before it, there is none.
  for {label, bot_user, expected} <- [
        {"the bot's user ID as a decimal string", 1_578_564_390_074_974_320,
         {:ok, "1578564390074974320"}},
        {"that it is unknown before READY", nil, {:error, :bot_user_unknown}}
      ] do
    test "bot_user_id gives #{label}" do
      bot_user = unquote(bot_user)
      stub(Bot.DiscordApiMock, :bot_user_id, fn -> bot_user end)

      assert ForumChannels.bot_user_id() == unquote(Macro.escape(expected))
    end
  end
end
