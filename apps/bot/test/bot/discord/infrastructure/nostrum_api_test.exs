defmodule Bot.Discord.Infrastructure.NostrumApiTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Infrastructure.NostrumApi

  # Nostrum 0.11 answers a call Discord answered with no body, such as an
  # interaction response created or a message deleted, with `:ok`, where
  # 0.10 answered `{:ok}`, the shape the Discord API port describes and
  # every caller matches: the adapter keeps the port's.
  test "gives a call Discord answered with no body as the port describes it, {:ok}" do
    assert NostrumApi.port_answer(:ok) == {:ok}
  end

  for {label, answer} <- [
        {"a decoded body", {:ok, %{id: 1}}},
        {"a raw body", {:ok, ~s({"id":"1"})}},
        {"a refusal", {:error, %{status_code: 403}}}
      ] do
    test "leaves #{label} as Nostrum gave it" do
      answer = unquote(Macro.escape(answer))

      assert NostrumApi.port_answer(answer) == answer
    end
  end
end
