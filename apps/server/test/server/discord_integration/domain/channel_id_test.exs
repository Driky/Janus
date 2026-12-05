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

  property "rejects anything but the decimal string of a snowflake" do
    invalid =
      one_of([
        # Too large for 64 bits.
        map(integer((@max_snowflake + 1)..(@max_snowflake * 1_000)), &Integer.to_string/1),
        # Zero, or a leading zero.
        map(integer(0..@max_snowflake), &("0" <> Integer.to_string(&1))),
        constant(""),
        # Not only digits: a sign, spaces, letters.
        map(integer(1..@max_snowflake), &("-" <> Integer.to_string(&1))),
        map(integer(1..@max_snowflake), &(" " <> Integer.to_string(&1))),
        map(integer(1..@max_snowflake), &(Integer.to_string(&1) <> "\n")),
        map(tuple({integer(1..@max_snowflake), string(?a..?z, min_length: 1)}), fn {id, text} ->
          Integer.to_string(id) <> text
        end),
        # Not a string at all: the integer itself, or nothing.
        integer(1..@max_snowflake),
        constant(nil)
      ])

    expected_message = ChannelId.rule()

    check all value <- invalid do
      assert ChannelId.new(value) == {:error, {:invalid, expected_message}}
    end
  end

  # Clients read it in the 422 for a refused forum channel ID.
  test "states its rule in words" do
    assert ChannelId.rule() == "a Discord channel ID is the decimal string of a 64-bit snowflake"
  end

  # The API spec validates a forum channel ID with this pattern, so it must
  # accept exactly the strings of digits the domain accepts.
  property "its pattern matches exactly the strings of digits it accepts" do
    {:ok, pattern} = Regex.compile(ChannelId.pattern())

    digits =
      one_of([
        map(integer(0..(@max_snowflake * 2)), &Integer.to_string/1),
        # Around 2^64, where the pattern spells out each digit.
        map(
          integer((@max_snowflake - 1_000_000)..(@max_snowflake + 1_000_000)),
          &Integer.to_string/1
        ),
        string(?0..?9, max_length: 22)
      ])

    check all value <- digits, max_runs: 1_000 do
      assert Regex.match?(pattern, value) == match?({:ok, _id}, ChannelId.new(value))
    end
  end
end
