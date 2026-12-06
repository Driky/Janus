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

  property "rejects anything but the decimal string of a snowflake" do
    invalid =
      one_of([
        # Too large for 64 bits.
        map(integer((@max_snowflake + 1)..(@max_snowflake * 1_000)), &Integer.to_string/1),
        # Zero, or a leading zero.
        map(integer(0..@max_snowflake), &("0" <> Integer.to_string(&1))),
        constant(""),
        # Not only digits: a sign, a final newline, letters.
        map(integer(1..@max_snowflake), &("-" <> Integer.to_string(&1))),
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
end
