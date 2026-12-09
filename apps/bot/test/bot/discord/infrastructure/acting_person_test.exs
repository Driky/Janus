defmodule Bot.Discord.Infrastructure.ActingPersonTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog
  import Mox

  alias Bot.Discord.Domain.DiscordMember
  alias Bot.Discord.Infrastructure.ActingPerson
  alias Nostrum.Struct.Guild
  alias Nostrum.Struct.Guild.Role
  alias Nostrum.Struct.Interaction

  setup :set_mox_private
  setup :verify_on_exit!

  @guild_id 1_100_000_000_000_000_001
  @user_id 80_351_110_224_678_912
  @owner_id 1_500_000_000_000_000_001

  # Not knowing the member's admin rights never costs them their Person:
  # a guild fetch that crashes, as Nostrum's REST call can, leaves them
  # with no admin rights, and the Person is resolved all the same.
  test "resolves the Person as no Discord server admin when fetching the guild raises" do
    interaction = guild_interaction()

    expected_member = %DiscordMember{
      user_id: Integer.to_string(@user_id),
      display_name: "ada",
      server_id: Integer.to_string(@guild_id),
      discord_server_admin?: false
    }

    test_pid = self()
    resolved = %{person_id: "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f", created?: false, roles: []}

    stub(Bot.DiscordApiMock, :cached_guild, fn @guild_id -> {:error, :not_found} end)
    stub(Bot.DiscordApiMock, :fetch_guild, fn @guild_id -> raise ArgumentError, "no guild" end)

    expect(Bot.ServerMock, :resolve_person, fn member ->
      send(test_pid, {:resolved, member})
      {:ok, resolved}
    end)

    capture_log(fn -> ActingPerson.resolve(interaction) end)

    assert_received {:resolved, ^expected_member}
  end

  # A handler that gates on who acts, as /setup does, reads the member
  # from here, so the member is read once per interaction; one that acts
  # for the Person, as drafting an event does, reads the Person.
  test "returns the acting member with the Person it resolved" do
    interaction = guild_interaction()

    expected_member = %DiscordMember{
      user_id: Integer.to_string(@user_id),
      display_name: "ada",
      server_id: Integer.to_string(@guild_id),
      discord_server_admin?: false
    }

    resolved = %{person_id: "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f", created?: false, roles: []}

    stub(Bot.DiscordApiMock, :cached_guild, fn @guild_id -> {:ok, guild_without_admins()} end)
    stub(Bot.ServerMock, :resolve_person, fn _member -> {:ok, resolved} end)

    assert ActingPerson.resolve(interaction) == {:resolved, expected_member, resolved}
  end

  # The handler still gets the member, to gate on or to answer, and knows
  # it has no Person to act for: the server client logged why.
  test "returns the acting member alone when the server could not resolve the Person" do
    interaction = guild_interaction()

    expected_member = %DiscordMember{
      user_id: Integer.to_string(@user_id),
      display_name: "ada",
      server_id: Integer.to_string(@guild_id),
      discord_server_admin?: false
    }

    stub(Bot.DiscordApiMock, :cached_guild, fn @guild_id -> {:ok, guild_without_admins()} end)
    stub(Bot.ServerMock, :resolve_person, fn _member -> {:error, :timeout} end)

    {result, _log} = with_log(fn -> ActingPerson.resolve(interaction) end)

    assert result == {:unresolved, expected_member}
  end

  # A bug in a port must not reach the handler: it learns only that there
  # is no member to gate on, the crash being logged here.
  test "returns an error when resolving the Person crashes" do
    interaction = guild_interaction()

    stub(Bot.DiscordApiMock, :cached_guild, fn @guild_id -> {:ok, guild_without_admins()} end)
    stub(Bot.ServerMock, :resolve_person, fn _member -> raise ArgumentError, "bad port" end)

    {result, _log} = with_log(fn -> ActingPerson.resolve(interaction) end)

    assert result == :error
  end

  # A guild interaction as Nostrum hands it to consumers, by the member
  # Ada, who holds no role.
  defp guild_interaction do
    Interaction.to_struct(%{
      id: "1300000000000000001",
      type: 2,
      guild_id: Integer.to_string(@guild_id),
      member: %{roles: [], user: %{id: Integer.to_string(@user_id), username: "ada"}}
    })
  end

  # A guild Ada does not own, where @everyone grants no permission.
  defp guild_without_admins do
    %Guild{
      id: @guild_id,
      owner_id: @owner_id,
      roles: %{@guild_id => %Role{id: @guild_id, permissions: 0}}
    }
  end
end
