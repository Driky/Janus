defmodule Bot.DiscordSetupTest do
  use ExUnit.Case, async: true

  alias Bot.DiscordSetup.FakeTerminal

  @token "a-bot-token"
  @guild_id "1100000000000000001"

  @tag :tmp_dir
  test "writes the token and the chosen test guild to .env", %{tmp_dir: tmp_dir} do
    env_path = Path.join(tmp_dir, ".env")
    terminal = FakeTerminal.new([""], secrets: [@token])
    expected = "DISCORD_BOT_TOKEN='#{@token}'\nDISCORD_TEST_GUILD_ID='#{@guild_id}'\n"

    assert Bot.DiscordSetup.run(setup(env_path, terminal, &discord/2)) == :ok
    assert File.read!(env_path) == expected
  end

  defp setup(env_path, terminal, get) do
    %{env_path: env_path, terminal: terminal, get: get, ignored?: fn _path -> true end}
  end

  # Discord, for a valid token whose bot is in one guild.
  defp discord("https://discord.com/api/v10/users/@me", _headers) do
    {:ok, 200, ~s({"id": "1100000000000000042", "username": "Janus"})}
  end

  defp discord("https://discord.com/api/v10/oauth2/applications/@me", _headers) do
    {:ok, 200, ~s({"id": "1100000000000000007", "name": "Janus"})}
  end

  defp discord("https://discord.com/api/v10/users/@me/guilds", _headers) do
    {:ok, 200, ~s([{"id": "#{@guild_id}", "name": "Janus test"}])}
  end
end
