defmodule Server.DomainEvents.CrashTest do
  use ExUnit.Case, async: true

  alias Server.DomainEvents.Crash

  # An exit from GenServer.call carries the call's message, which can hold
  # what a domain event carried: the banner names the call by its arity.
  test "prints an exit from a call without the call's arguments" do
    message = {:archive, %{"event_id" => "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"}}
    reason = {:timeout, {GenServer, :call, [self(), message, 5_000]}}
    expected_banner = "** (exit) exited in: GenServer.call/3\n    ** (EXIT) time out"

    assert banner(:exit, reason) == expected_banner
  end

  # Any other exit reason but an atom can carry what the process held, so
  # the banner says only what kind of term it was.
  test "prints an exit whose reason is not an atom as the type of the reason" do
    reason = {:bad_payload, %{"event_id" => "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"}}
    expected_banner = "** (exit) a tuple of 2 elements"

    assert banner(:exit, reason) == expected_banner
  end

  # A thrown value can be anything the handler held.
  test "prints a throw as the type of the value thrown, not the value" do
    thrown = %{"event_id" => "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"}
    expected_banner = "** (throw) a map"

    assert banner(:throw, thrown) == expected_banner
  end

  # An exception's message can carry runtime terms, and a caught error
  # arrives as Erlang raised it, so the banner names only the exception's
  # module, the Elixir one for an Erlang error; a Postgrex error from
  # Postgres adds its error code, which holds no value, never its detail.
  for {label, reason, expected_banner} <- [
        {"a failed match on a payload", {:badmatch, %{"event_id" => "an ID"}}, "** (MatchError)"},
        {"a raised message holding a value", %RuntimeError{message: "no event an ID"},
         "** (RuntimeError)"},
        {"an Erlang badarg", :badarg, "** (ArgumentError)"},
        {"a Postgres unique violation with its key values in its detail",
         %Postgrex.Error{
           postgres: %{
             code: :unique_violation,
             message: "duplicate key value",
             detail: "Key (event_id)=(an ID) already exists."
           }
         }, "** (Postgrex.Error) unique_violation"}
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
