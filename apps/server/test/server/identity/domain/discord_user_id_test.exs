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

    check all value <- invalid do
      assert {:error, {:invalid, _message}} = DiscordUserId.new(value)
    end
  end

  # The API spec validates requests with this pattern, so it must accept
  # exactly the strings of digits the domain accepts.
  property "its pattern matches exactly the strings of digits it accepts" do
    {:ok, pattern} = Regex.compile(DiscordUserId.pattern())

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
      assert Regex.match?(pattern, value) == match?({:ok, _id}, DiscordUserId.new(value))
    end
  end
end
