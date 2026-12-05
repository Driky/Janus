defmodule Bot.DiscordSetup.GuildChoiceTest do
  use ExUnit.Case, async: true

  alias Bot.DiscordSetup.FakeTerminal
  alias Bot.DiscordSetup.GuildChoice

  @invite_url "https://discord.com/oauth2/authorize?client_id=1100000000000000007"

  test "proposes the bot's only guild and takes it on Enter" do
    guild = %{id: "1100000000000000001", name: "Janus test"}
    terminal = FakeTerminal.new([""])
    source = source(fn -> {:ok, [guild]} end)

    assert GuildChoice.choose(source, terminal) == {:ok, guild}
  end

  test "skips the test guild when the developer declines the bot's only guild" do
    guild = %{id: "1100000000000000001", name: "Janus test"}
    terminal = FakeTerminal.new(["n"])
    source = source(fn -> {:ok, [guild]} end)

    assert GuildChoice.choose(source, terminal) == {:ok, nil}
  end

  test "lists the bot's guilds by number and takes the one picked" do
    first = %{id: "1100000000000000001", name: "Janus test"}
    second = %{id: "1100000000000000002", name: "Raid night"}
    expected_line = "  2. Raid night (1100000000000000002)"
    terminal = FakeTerminal.new(["2"])
    source = source(fn -> {:ok, [first, second]} end)

    assert GuildChoice.choose(source, terminal) == {:ok, second}
    assert FakeTerminal.output() =~ expected_line
  end

  test "skips the test guild on Enter when the bot is in several and none is set yet" do
    first = %{id: "1100000000000000001", name: "Janus test"}
    second = %{id: "1100000000000000002", name: "Raid night"}
    terminal = FakeTerminal.new([""])
    source = source(fn -> {:ok, [first, second]} end)

    assert GuildChoice.choose(source, terminal) == {:ok, nil}
  end

  test "keeps the test guild already in .env on Enter when the bot is still in it" do
    first = %{id: "1100000000000000001", name: "Janus test"}
    second = %{id: "1100000000000000002", name: "Raid night"}
    terminal = FakeTerminal.new([""])
    source = source(fn -> {:ok, [first, second]} end, second.id)

    assert GuildChoice.choose(source, terminal) == {:ok, second}
  end

  test "skips the test guild on s even when one is already in .env" do
    first = %{id: "1100000000000000001", name: "Janus test"}
    second = %{id: "1100000000000000002", name: "Raid night"}
    terminal = FakeTerminal.new(["s"])
    source = source(fn -> {:ok, [first, second]} end, second.id)

    assert GuildChoice.choose(source, terminal) == {:ok, nil}
  end

  test "asks again after an answer that is not one of the listed numbers" do
    first = %{id: "1100000000000000001", name: "Janus test"}
    second = %{id: "1100000000000000002", name: "Raid night"}
    terminal = FakeTerminal.new(["3", "two", "1"])
    source = source(fn -> {:ok, [first, second]} end)

    assert GuildChoice.choose(source, terminal) == {:ok, first}
  end

  test "shows the invite link when the bot is in no guild, then lists them again on Enter" do
    guild = %{id: "1100000000000000001", name: "Janus test"}
    terminal = FakeTerminal.new(["", ""])
    send(self(), {:guilds, []})
    send(self(), {:guilds, [guild]})
    source = source(&next_guilds/0)

    assert GuildChoice.choose(source, terminal) == {:ok, guild}
    assert FakeTerminal.output() =~ @invite_url
  end

  test "skips the test guild on s while waiting for the bot to join one" do
    terminal = FakeTerminal.new(["s"])
    send(self(), {:guilds, []})
    source = source(&next_guilds/0)

    assert GuildChoice.choose(source, terminal) == {:ok, nil}
  end

  # With the token piped in, standard input can close before the bot joins
  # a guild; waiting for an Enter that cannot come would loop for ever.
  test "skips the test guild when standard input closes while waiting for the bot to join" do
    terminal = FakeTerminal.new([])
    send(self(), {:guilds, []})
    source = source(&next_guilds/0)

    assert GuildChoice.choose(source, terminal) == {:ok, nil}
  end

  # Standard input closes at this prompt when only the token was piped in.
  test "takes the default as for Enter when standard input closes at the guild prompt" do
    first = %{id: "1100000000000000001", name: "Janus test"}
    second = %{id: "1100000000000000002", name: "Raid night"}
    terminal = FakeTerminal.new([])
    source = source(fn -> {:ok, [first, second]} end, second.id)

    assert GuildChoice.choose(source, terminal) == {:ok, second}
  end

  test "stops with the error when the guilds cannot be listed" do
    error = {:error, "Could not reach Discord for GET /users/@me/guilds: :timeout."}
    terminal = FakeTerminal.new([])
    source = source(fn -> error end)

    assert GuildChoice.choose(source, terminal) == error
  end

  defp source(fetch_guilds, current_guild_id \\ nil) do
    %{fetch_guilds: fetch_guilds, invite_url: @invite_url, current_guild_id: current_guild_id}
  end

  # Each call lists the guilds of the next {:guilds, list} message, as
  # Discord would after the bot joins one.
  defp next_guilds do
    receive do
      {:guilds, guilds} -> {:ok, guilds}
    after
      0 -> flunk("listed the guilds more often than expected")
    end
  end
end
