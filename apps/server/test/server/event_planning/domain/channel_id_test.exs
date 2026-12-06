defmodule Server.EventPlanning.Domain.ChannelIdTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Server.EventPlanning.Domain.ChannelId

  # Discord channel IDs, a forum's and a forum post's alike, are
  # snowflakes: unsigned 64-bit integers.
  @max_snowflake 0xFFFF_FFFF_FFFF_FFFF

  property "accepts every snowflake as its decimal string and keeps that string" do
    check all snowflake <- integer(1..@max_snowflake) do
      decimal = Integer.to_string(snowflake)

      assert {:ok, %ChannelId{value: ^decimal}} = ChannelId.new(decimal)
    end
  end
end
