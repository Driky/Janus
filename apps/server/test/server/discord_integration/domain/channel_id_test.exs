defmodule Server.DiscordIntegration.Domain.ChannelIdTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Server.DiscordIntegration.Domain.ChannelId

  # Discord channel IDs are snowflakes: unsigned 64-bit integers.
  @max_snowflake 0xFFFF_FFFF_FFFF_FFFF

  property "accepts every snowflake as its decimal string and keeps that string" do
    check all snowflake <- integer(1..@max_snowflake) do
      decimal = Integer.to_string(snowflake)

      assert {:ok, %ChannelId{value: ^decimal}} = ChannelId.new(decimal)
    end
  end

  # Clients read it in the 422 for a refused forum channel ID.
  test "states its rule in words" do
    assert ChannelId.rule() == "a Discord channel ID is the decimal string of a 64-bit snowflake"
  end
end
