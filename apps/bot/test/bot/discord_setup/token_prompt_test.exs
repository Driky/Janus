defmodule Bot.DiscordSetup.TokenPromptTest do
  use ExUnit.Case, async: true

  alias Bot.DiscordSetup.FakeTerminal
  alias Bot.DiscordSetup.TokenPrompt

  # A password manager's command line piped into the task, for example.
  test "reads the token from standard input when it is not a terminal" do
    token = "piped-token"
    terminal = FakeTerminal.new([token], interactive?: false)

    assert TokenPrompt.read(nil, terminal) == {:ok, token}
  end

  test "reads the token with the input hidden in a terminal" do
    token = "typed-token"
    terminal = FakeTerminal.new([], secrets: [token])

    assert TokenPrompt.read(nil, terminal) == {:ok, token}
  end

  test "keeps the token already in .env on Enter" do
    existing_token = "token-in-env"
    terminal = FakeTerminal.new([""])

    assert TokenPrompt.read(existing_token, terminal) == {:ok, existing_token}
  end
end
