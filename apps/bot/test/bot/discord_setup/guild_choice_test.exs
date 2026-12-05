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

  defp source(fetch_guilds, current_guild_id \\ nil) do
    %{fetch_guilds: fetch_guilds, invite_url: @invite_url, current_guild_id: current_guild_id}
  end
end
