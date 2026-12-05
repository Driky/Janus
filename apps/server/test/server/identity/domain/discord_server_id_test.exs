defmodule Server.Identity.Domain.DiscordServerIdTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Server.Identity.Domain.DiscordServerId

  # Discord server (guild) IDs are snowflakes: unsigned 64-bit integers.
  @max_snowflake 0xFFFF_FFFF_FFFF_FFFF

  property "accepts every snowflake as its decimal string and keeps that string" do
    check all snowflake <- integer(1..@max_snowflake) do
      decimal = Integer.to_string(snowflake)

      assert {:ok, %DiscordServerId{value: ^decimal}} = DiscordServerId.new(decimal)
    end
  end

  # Clients read it in the 422 for a refused Discord server ID.
  test "states its rule in words, naming a Discord server ID" do
    assert DiscordServerId.rule() ==
             "a Discord server ID is the decimal string of a 64-bit snowflake"
  end
end
