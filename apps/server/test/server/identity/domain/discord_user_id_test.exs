defmodule Server.Identity.Domain.DiscordUserIdTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Server.Identity.Domain.DiscordUserId

  # Discord user IDs are snowflakes: unsigned 64-bit integers.
  @max_snowflake 0xFFFF_FFFF_FFFF_FFFF

  property "accepts every snowflake as its decimal string and keeps that string" do
    check all snowflake <- integer(1..@max_snowflake) do
      decimal = Integer.to_string(snowflake)

      assert {:ok, %DiscordUserId{value: ^decimal}} = DiscordUserId.new(decimal)
    end
  end
end
