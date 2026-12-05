defmodule Bot.Discord.Infrastructure.CrashTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Infrastructure.Crash

  # An exit from GenServer.call carries the call's message, which while
  # handling an interaction can hold the member's names: the banner names
  # the call by its arity instead.
  test "prints an exit from a call without the call's arguments" do
    message = {:resolve, %{display_name: "Ada"}}
    reason = {:timeout, {GenServer, :call, [self(), message, 5_000]}}
    expected_banner = "** (exit) exited in: GenServer.call/3\n    ** (EXIT) time out"

    assert banner(:exit, reason) == expected_banner
  end

  # The crash as formatted with no stack frames, which leaves the banner.
  defp banner(kind, reason),
    do: kind |> Crash.format_without_arguments(reason, []) |> String.trim_trailing()
end
