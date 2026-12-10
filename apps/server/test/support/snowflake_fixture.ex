defmodule Server.SnowflakeFixture do
  @moduledoc """
  Fresh snowflakes for the tests that write rows keyed by a Discord ID: a
  Discord user ID (`identity.discord_accounts`), a Discord server ID
  (`discord_integration.server_settings`), or the Discord interaction in a
  draft request's idempotency key (`event_planning.draft_requests`).

  Async test modules run at once, each test inside a SQL sandbox
  transaction of its own. Two tests that insert the same key wait on each
  other until one of them ends, and two that insert two keys in opposite
  orders deadlock. A snowflake from here is one no other call gives in the
  whole test run, so tests that take theirs from here never share a key.
  """

  # Test support, outside the layers, like the other case templates.
  use Boundary, top_level?: true, check: [in: false, out: false]

  # 19 digits, as Discord's snowflakes have today, far below 2^64 - 1. The
  # snowflakes from here run up from it and stay below 1300000000000000000,
  # apart from every snowflake the tests write as a literal (those start
  # with 11, 13, 15 or 18, or have 17 digits).
  @first_snowflake 1_200_000_000_000_000_000

  @doc """
  A snowflake no other call gives in this test run, as its decimal string:
  digits only, no leading zero, within the 64 bits the domain takes.
  """
  @spec unique_snowflake() :: String.t()
  def unique_snowflake,
    do: Integer.to_string(@first_snowflake + System.unique_integer([:positive, :monotonic]))
end
