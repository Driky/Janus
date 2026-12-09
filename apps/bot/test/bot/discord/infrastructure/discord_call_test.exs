defmodule Bot.Discord.Infrastructure.DiscordCallTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Infrastructure.DiscordCall

  test "returns what the call returned when it does not crash" do
    refusal = {:error, %Nostrum.Error.ApiError{status_code: 404, response: %{code: 10_015}}}

    assert DiscordCall.guarded(fn -> {:ok, %{}} end) == {:ok, %{}}
    assert DiscordCall.guarded(fn -> refusal end) == refusal
  end

  # A crash's message or thrown value may hold a member's names, so only
  # its formatting without them comes back.
  for {kind, crash, expected_banner} <- [
        {"raises", quote(do: raise("Ada Lovelace")), "** (RuntimeError)"},
        {"exits", quote(do: exit(:timeout)), "** (exit) time out"},
        {"throws", quote(do: throw({:name, "Ada Lovelace"})), "** (throw) a tuple"}
      ] do
    test "returns a call that #{kind} as crashed, formatted without what it carried" do
      {:crashed, formatted} = DiscordCall.guarded(fn -> unquote(crash) end)

      assert formatted =~ unquote(expected_banner)
      refute formatted =~ "Ada"
    end
  end
end
