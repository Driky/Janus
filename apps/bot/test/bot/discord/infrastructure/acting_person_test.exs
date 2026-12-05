defmodule Bot.Discord.Infrastructure.ActingPersonTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog
  import Mox

  alias Bot.Discord.Domain.DiscordMember
  alias Bot.Discord.Infrastructure.ActingPerson
  alias Nostrum.Struct.Interaction

  setup :verify_on_exit!

  @guild_id 1_100_000_000_000_000_001
  @user_id 80_351_110_224_678_912

  # Not knowing the member's admin rights never costs them their Person:
  # a guild fetch that crashes, as Nostrum's REST call can, leaves them
  # with no admin rights, and the Person is resolved all the same.
  test "resolves the Person as no server admin when fetching the guild raises" do
    interaction =
      Interaction.to_struct(%{
        id: "1300000000000000001",
        type: 2,
        guild_id: Integer.to_string(@guild_id),
        member: %{roles: [], user: %{id: Integer.to_string(@user_id), username: "ada"}}
      })

    expected_member = %DiscordMember{
      user_id: Integer.to_string(@user_id),
      display_name: "ada",
      server_id: Integer.to_string(@guild_id),
      server_admin?: false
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
end
