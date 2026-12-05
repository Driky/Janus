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

  # Any other exit reason but an atom can carry what the process held, so
  # the banner says only what kind of term it was.
  test "prints an exit whose reason is not an atom as the type of the reason" do
    reason = {:bad_member, %{display_name: "Ada"}}
    expected_banner = "** (exit) a tuple of 2 elements"

    assert banner(:exit, reason) == expected_banner
  end

  # A thrown value can be anything the handler held, the member's names
  # included, so the banner says only what kind of value it was.
  test "prints a throw as the type of the value thrown, not the value" do
    thrown = %{display_name: "Ada"}
    expected_banner = "** (throw) a map"

    assert banner(:throw, thrown) == expected_banner
  end

  # An exception's message can carry runtime terms, such as the value a
  # match failed on or the map a key was missing from, and a caught error
  # arrives as Erlang raised it, so the banner names only the exception's
  # module, the Elixir one for an Erlang error. The stack frames say where.
  for {label, reason, expected_banner} <- [
        {"a failed match on a term holding a name", {:badmatch, %{display_name: "Ada"}},
         "** (MatchError)"},
        {"a missing key in a map holding a name",
         %KeyError{key: :user_id, term: %{display_name: "Ada"}}, "** (KeyError)"},
        {"a raised message holding a name", %RuntimeError{message: "no Person for Ada"},
         "** (RuntimeError)"},
        {"an Erlang badarg", :badarg, "** (ArgumentError)"}
      ] do
    test "prints an error as its exception's module only: #{label}" do
      reason = unquote(Macro.escape(reason))

      assert banner(:error, reason) == unquote(expected_banner)
    end
  end

  # The crash as formatted with no stack frames, which leaves the banner.
  defp banner(kind, reason),
    do: kind |> Crash.format_without_arguments(reason, []) |> String.trim_trailing()
end
