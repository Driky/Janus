defmodule Bot.Discord.Infrastructure.ActingMemberTest do
  use ExUnit.Case, async: true

  import Bot.Test.ProcessLog

  alias Bot.Discord.Domain.DiscordMember
  alias Bot.Discord.Infrastructure.ActingMember
  alias Nostrum.Struct.Guild
  alias Nostrum.Struct.Guild.Role
  alias Nostrum.Struct.Interaction

  import Bot.Test.Interactions, only: [stub_guild_without_admin_rights: 0]
  import Mox

  setup :set_mox_private
  setup :verify_on_exit!

  # The tests about something else find no admin rights in the guild.
  setup do
    stub_guild_without_admin_rights()
  end

  # Discord's ADMINISTRATOR permission bit.
  @administrator 0x8

  @guild_id 1_100_000_000_000_000_001
  @user_id 80_351_110_224_678_912
  @admin_role_id 1_400_000_000_000_000_001
  @manage_server_role_id 1_400_000_000_000_000_002

  # Discord's MANAGE_GUILD permission bit, shown as Manage Server.
  @manage_guild 0x20

  # ActingMember logs in the process that reads the member, so the tests
  # that check a line holds no member's name read the test process's log
  # only: the tests running alongside log too, and a line of theirs may
  # hold the same letters.

  # Interactions built the way Nostrum builds them from Discord's payloads,
  # decoded with atom keys: in a guild the user comes under member, in a DM
  # on its own.
  for {label, payload} <- [
        {"in a guild",
         %{
           id: "1300000000000000001",
           type: 2,
           guild_id: "1100000000000000001",
           member: %{
             nick: "Ada at the club",
             roles: [],
             user: %{
               id: "18446744073709551615",
               username: "ada",
               global_name: "Ada Lovelace"
             }
           }
         }},
        {"in a DM",
         %{
           id: "1300000000000000001",
           type: 2,
           user: %{
             id: "18446744073709551615",
             username: "ada",
             global_name: "Ada Lovelace"
           }
         }}
      ] do
    test "takes the user's ID as a decimal string and their global display name #{label}" do
      interaction = Interaction.to_struct(unquote(Macro.escape(payload)))
      expected = %{user_id: "18446744073709551615", display_name: "Ada Lovelace"}

      member = ActingMember.from_interaction(interaction)

      assert Map.take(member, [:user_id, :display_name]) == expected
    end
  end

  # A user who never set a display name on Discord has no global name. One
  # that is only whitespace, such as ideographic spaces, the server would
  # trim to blank and refuse, so that member would never get a Person.
  for {label, global_name} <- [
        {"has no global display name", nil},
        {"has a global display name that is only whitespace", "\u3000 \u3000"}
      ] do
    test "takes the username when the user #{label}" do
      payload = %{
        id: "1300000000000000001",
        type: 2,
        user: %{id: "80351110224678912", username: "ada", global_name: unquote(global_name)}
      }

      expected = %DiscordMember{user_id: "80351110224678912", display_name: "ada"}

      assert payload |> Interaction.to_struct() |> ActingMember.from_interaction() == expected
    end
  end

  # The server the member acts in travels as plain data, the decimal string
  # of the guild's snowflake.
  test "takes the Discord server of a guild interaction as the one the member acts in" do
    payload = %{
      id: "1300000000000000001",
      type: 2,
      guild_id: "1100000000000000001",
      member: %{roles: [], user: %{id: "80351110224678912", username: "ada"}}
    }

    expected_server_id = "1100000000000000001"

    member = payload |> Interaction.to_struct() |> ActingMember.from_interaction()

    assert member.server_id == expected_server_id
  end

  # Nostrum drops the permissions Discord sends with the interaction's
  # member, so they are worked out from the member's roles, which the
  # interaction carries, and the guild's roles and owner, which Nostrum's
  # guild cache keeps current.
  for {label, member_role_ids, guild} <- [
        {"a role of theirs grants Administrator", [@admin_role_id],
         %Guild{
           id: @guild_id,
           owner_id: 1,
           roles: %{
             @admin_role_id => %Role{id: @admin_role_id, permissions: @administrator}
           }
         }},
        {"the @everyone role grants Administrator", [],
         %Guild{
           id: @guild_id,
           owner_id: 1,
           roles: %{@guild_id => %Role{id: @guild_id, permissions: @administrator}}
         }},
        {"they own the guild", [],
         %Guild{
           id: @guild_id,
           owner_id: @user_id,
           roles: %{@guild_id => %Role{id: @guild_id, permissions: 0}}
         }}
      ] do
    test "holds admin rights in the Discord server when #{label}" do
      guild = unquote(Macro.escape(guild))
      interaction = guild_interaction(unquote(member_role_ids))

      stub(Bot.DiscordApiMock, :cached_guild, fn @guild_id -> {:ok, guild} end)

      assert ActingMember.from_interaction(interaction).discord_server_admin?
    end
  end

  # Manage Server lets a member change a server's settings in Discord, but
  # only Administrator makes them Discord server admin here.
  for {label, member_role_ids} <- [
        {"their only role grants Manage Server, not Administrator", [@manage_server_role_id]},
        {"a role grants Administrator but they do not hold it", []}
      ] do
    test "holds no admin rights in the Discord server when #{label}" do
      member_role_ids = unquote(member_role_ids)

      guild = %Guild{
        id: @guild_id,
        owner_id: 1,
        roles: %{
          @guild_id => %Role{id: @guild_id, permissions: 0},
          @admin_role_id => %Role{id: @admin_role_id, permissions: @administrator},
          @manage_server_role_id => %Role{id: @manage_server_role_id, permissions: @manage_guild}
        }
      }

      stub(Bot.DiscordApiMock, :cached_guild, fn @guild_id -> {:ok, guild} end)

      refute ActingMember.from_interaction(guild_interaction(member_role_ids)).discord_server_admin?
    end
  end

  # The cache can miss a guild, such as one whose GUILD_CREATE has not come
  # in yet after a reconnect: Discord's REST API then answers.
  test "fetches the guild from Discord when the cache does not hold it" do
    guild = %Guild{
      id: @guild_id,
      owner_id: 1,
      roles: %{@admin_role_id => %Role{id: @admin_role_id, permissions: @administrator}}
    }

    stub(Bot.DiscordApiMock, :cached_guild, fn @guild_id -> {:error, :not_found} end)
    expect(Bot.DiscordApiMock, :fetch_guild, fn @guild_id -> {:ok, guild} end)

    assert ActingMember.from_interaction(guild_interaction([@admin_role_id])).discord_server_admin?
  end

  # Not knowing the rights must never grant them. The line names the guild
  # and the user by ID: never the member's names.
  test "holds no admin rights, and says why by IDs only, when neither the cache nor Discord gives the guild" do
    refusal = {:error, :timeout}
    username = "ada"

    expected_line =
      "Could not read the admin rights of Discord user #{@user_id} in guild #{@guild_id}, " <>
        "so they count as no Discord server admin: the guild cache does not hold the guild " <>
        "and fetching it failed (:timeout)."

    stub(Bot.DiscordApiMock, :cached_guild, fn @guild_id -> {:error, :not_found} end)
    stub(Bot.DiscordApiMock, :fetch_guild, fn @guild_id -> refusal end)

    {member, log} =
      with_log_of([self()], fn ->
        ActingMember.from_interaction(guild_interaction([@admin_role_id]))
      end)

    refute member.discord_server_admin?
    assert log =~ "[warning] " <> expected_line
    refute log =~ username
  end

  # Nostrum queues a REST call behind Discord's rate limits with no time
  # limit, so a fetch that hangs must not hold up the interaction.
  test "holds no admin rights, and says why by IDs only, when fetching the guild takes too long" do
    timeout_ms = Application.fetch_env!(:bot, :guild_fetch_timeout_ms)
    username = "ada"

    expected_line =
      "Could not read the admin rights of Discord user #{@user_id} in guild #{@guild_id}, " <>
        "so they count as no Discord server admin: the guild cache does not hold the guild " <>
        "and fetching it did not answer within #{timeout_ms} ms."

    stub(Bot.DiscordApiMock, :cached_guild, fn @guild_id -> {:error, :not_found} end)

    # Discord never answers: no message is ever sent to the fetching process.
    stub(Bot.DiscordApiMock, :fetch_guild, fn @guild_id ->
      receive do
        :never_sent -> {:error, :never_sent}
      end
    end)

    {member, log} =
      with_log_of([self()], fn ->
        ActingMember.from_interaction(guild_interaction([@admin_role_id]))
      end)

    refute member.discord_server_admin?
    assert log =~ "[warning] " <> expected_line
    refute log =~ username
  end

  # Nostrum's REST call can crash: its ratelimiter call exits when the
  # ratelimiter dies mid-call, picking one raises when none is registered,
  # and decoding raises on a payload it cannot read. The line names the
  # cause by its kind and the exception's module or the reason's tag only,
  # since the rest of an error can carry the member's names.
  for {label, failing_fetch, expected_cause} <- [
        {"raises", quote(do: fn _guild_id -> raise ArgumentError, "no guild for ada" end),
         "error ArgumentError"},
        {"exits",
         quote(do: fn _guild_id -> exit({:noproc, {:gen_statem, :call, [:limiter, "ada"]}}) end),
         "exit :noproc"},
        {"throws", quote(do: fn _guild_id -> throw({:no_guild, "ada"}) end), "throw :no_guild"}
      ] do
    test "holds no admin rights, and says why by IDs only, when fetching the guild #{label}" do
      username = "ada"

      expected_line =
        "Could not read the admin rights of Discord user #{@user_id} in guild #{@guild_id}, " <>
          "so they count as no Discord server admin: the guild cache does not hold the guild " <>
          "and fetching it crashed (#{unquote(expected_cause)})."

      stub(Bot.DiscordApiMock, :cached_guild, fn @guild_id -> {:error, :not_found} end)
      stub(Bot.DiscordApiMock, :fetch_guild, unquote(failing_fetch))

      {member, log} =
        with_log_of([self()], fn ->
          ActingMember.from_interaction(guild_interaction([@admin_role_id]))
        end)

      refute member.discord_server_admin?
      assert log =~ "[warning] " <> expected_line
      refute log =~ username
    end
  end

  # A kill cannot be caught inside the fetch, and a process linked to it
  # (another one stopping its work, say) can bring it down from outside;
  # neither must take the interaction down with it.
  test "holds no admin rights, and says why by IDs only, when the guild fetch is killed" do
    username = "ada"

    expected_line =
      "Could not read the admin rights of Discord user #{@user_id} in guild #{@guild_id}, " <>
        "so they count as no Discord server admin: the guild cache does not hold the guild " <>
        "and fetching it crashed (exit :killed)."

    stub(Bot.DiscordApiMock, :cached_guild, fn @guild_id -> {:error, :not_found} end)
    stub(Bot.DiscordApiMock, :fetch_guild, fn @guild_id -> Process.exit(self(), :kill) end)

    {member, log} =
      with_log_of([self()], fn ->
        ActingMember.from_interaction(guild_interaction([@admin_role_id]))
      end)

    refute member.discord_server_admin?
    assert log =~ "[warning] " <> expected_line
    refute log =~ username
  end

  # Discord documents member as sent with every guild interaction, but
  # Nostrum's interaction makes it optional, so a payload without it, from a
  # Discord change or a Nostrum bug, must not cost the member their Person.
  test "holds no admin rights, and says why by IDs only, for a guild interaction without a member" do
    payload = %{
      id: "1300000000000000001",
      type: 2,
      guild_id: Integer.to_string(@guild_id),
      user: %{id: Integer.to_string(@user_id), username: "ada"}
    }

    username = "ada"

    expected_line =
      "Could not read the admin rights of Discord user #{@user_id} in guild #{@guild_id}, " <>
        "so they count as no Discord server admin: the interaction carries no member."

    {member, log} =
      with_log_of([self()], fn ->
        payload |> Interaction.to_struct() |> ActingMember.from_interaction()
      end)

    refute member.discord_server_admin?
    assert log =~ "[warning] " <> expected_line
    refute log =~ username
  end

  # Read where the acknowledgement must leave within Discord's 3 seconds,
  # so it reads neither the guild cache nor Discord, whose fetch can take
  # 2 seconds.
  for {label, guild_id, expected_server_id} <- [
        {"in a guild", "1100000000000000001", "1100000000000000001"},
        {"in a DM", nil, nil}
      ] do
    test "reads who acts, and in which Discord server, without their admin rights, #{label}" do
      payload = %{
        id: "1300000000000000001",
        type: 3,
        guild_id: unquote(guild_id),
        user: %{id: "80351110224678912", username: "ada"}
      }

      expected = %{user_id: "80351110224678912", server_id: unquote(expected_server_id)}

      assert payload |> Interaction.to_struct() |> ActingMember.ids() == expected
    end
  end

  # A /ping in the guild, by a member holding the roles `role_ids`.
  defp guild_interaction(role_ids) do
    Interaction.to_struct(%{
      id: "1300000000000000001",
      type: 2,
      guild_id: Integer.to_string(@guild_id),
      member: %{
        roles: Enum.map(role_ids, &Integer.to_string/1),
        user: %{id: Integer.to_string(@user_id), username: "ada"}
      }
    })
  end
end
