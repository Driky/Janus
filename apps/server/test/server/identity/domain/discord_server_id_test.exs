defmodule Server.Identity.Domain.DiscordServerIdTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Server.Identity.Domain.DiscordServerId
  alias Server.Identity.Domain.DomainError

  # Discord server (guild) IDs are snowflakes: unsigned 64-bit integers.
  @max_snowflake 0xFFFF_FFFF_FFFF_FFFF

  property "accepts every snowflake as its decimal string and keeps that string" do
    check all snowflake <- integer(1..@max_snowflake) do
      decimal = Integer.to_string(snowflake)

      assert {:ok, %DiscordServerId{value: ^decimal}} = DiscordServerId.new(decimal)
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
        # Not only digits: a sign, spaces, a final newline, letters.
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

    expected_message = DiscordServerId.rule()

    check all value <- invalid do
      assert DiscordServerId.new(value) == {:error, {:invalid, expected_message}}
    end
  end

  # The API spec validates requests with this pattern, so it must accept
  # exactly the strings of digits the domain accepts.
  property "its pattern matches exactly the strings of digits it accepts" do
    {:ok, pattern} = Regex.compile(DiscordServerId.pattern())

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
      assert Regex.match?(pattern, value) == match?({:ok, _id}, DiscordServerId.new(value))
    end
  end

  # Trusted input, such as tests and values checked upstream: a broken
  # rule raises the domain's error, never a bare match error.
  test "raises the domain error with its rule for trusted input that breaks it" do
    not_a_snowflake = "0123"
    expected_message = DiscordServerId.rule()

    assert_raise DomainError, expected_message, fn -> DiscordServerId.new!(not_a_snowflake) end
  end

  # Clients read it in the 422 for a refused Discord server ID.
  test "states its rule in words, naming a Discord server ID" do
    assert DiscordServerId.rule() ==
             "a Discord server ID is the decimal string of a 64-bit snowflake"
  end
end
