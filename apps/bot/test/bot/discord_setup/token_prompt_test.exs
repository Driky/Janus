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

  test "asks for a new token, hidden, when the developer replaces the one in .env" do
    existing_token = "token-in-env"
    new_token = "new-token"
    terminal = FakeTerminal.new(["n"], secrets: [new_token])

    assert TokenPrompt.read(existing_token, terminal) == {:ok, new_token}
  end

  test "stops when no token is typed" do
    terminal = FakeTerminal.new([], secrets: [""])

    assert {:error, message} = TokenPrompt.read(nil, terminal)
    assert message =~ "No bot token"
  end

  test "stops when standard input closes before a token is piped in" do
    terminal = FakeTerminal.new([], interactive?: false)

    assert {:error, message} = TokenPrompt.read(nil, terminal)
    assert message =~ "No bot token"
  end

  # Copying a token from the portal or a password manager can catch a space
  # or a Windows line ending.
  test "drops the spaces and line ending copied around a token" do
    pasted = "  pasted-token \r"
    expected = "pasted-token"
    terminal = FakeTerminal.new([pasted], interactive?: false)

    assert TokenPrompt.read(nil, terminal) == {:ok, expected}
  end

  # A .env written by hand can hold the variable with no value yet.
  test "asks for a token without offering to keep an empty one from .env" do
    empty_token = ""
    token = "typed-token"
    terminal = FakeTerminal.new([], secrets: [token])

    assert TokenPrompt.read(empty_token, terminal) == {:ok, token}
  end
end
