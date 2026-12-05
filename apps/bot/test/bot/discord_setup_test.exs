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

  @tag :tmp_dir
  test "keeps the existing token only if Discord still accepts it, and writes nothing otherwise",
       %{tmp_dir: tmp_dir} do
    env_path = Path.join(tmp_dir, ".env")
    content = "DISCORD_BOT_TOKEN='reset-in-the-portal'\n"
    File.write!(env_path, content)
    terminal = FakeTerminal.new([""])

    rejected = fn _url, _headers ->
      {:ok, 401, ~s({"message": "401: Unauthorized", "code": 0})}
    end

    assert {:error, message} = Bot.DiscordSetup.run(setup(env_path, terminal, rejected))
    assert message =~ "401 Unauthorized"
    assert File.read!(env_path) == content
  end

  @tag :tmp_dir
  test "writes no test guild when the developer skips it", %{tmp_dir: tmp_dir} do
    env_path = Path.join(tmp_dir, ".env")
    terminal = FakeTerminal.new(["n"], secrets: [@token])
    expected = "DISCORD_BOT_TOKEN='#{@token}'\n"

    assert Bot.DiscordSetup.run(setup(env_path, terminal, &discord/2)) == :ok
    assert File.read!(env_path) == expected
  end

  @tag :tmp_dir
  test "offers the test guild already in .env as the default on a rerun", %{tmp_dir: tmp_dir} do
    env_path = Path.join(tmp_dir, ".env")
    other_guild_id = "1100000000000000002"
    File.write!(env_path, "DISCORD_TEST_GUILD_ID='#{other_guild_id}'\n")
    terminal = FakeTerminal.new([""], secrets: [@token])
    expected = "DISCORD_TEST_GUILD_ID='#{other_guild_id}'\nDISCORD_BOT_TOKEN='#{@token}'\n"

    in_two_guilds = fn
      "https://discord.com/api/v10/users/@me/guilds", _headers ->
        {:ok, 200,
         ~s([{"id": "#{@guild_id}", "name": "Janus test"}, {"id": "#{other_guild_id}", "name": "Raid night"}])}

      url, headers ->
        discord(url, headers)
    end

    assert Bot.DiscordSetup.run(setup(env_path, terminal, in_two_guilds)) == :ok
    assert File.read!(env_path) == expected
  end

  @tag :tmp_dir
  test "stops before asking for the token when git does not ignore .env", %{tmp_dir: tmp_dir} do
    env_path = Path.join(tmp_dir, ".env")
    terminal = FakeTerminal.new([], secrets: [@token])
    not_ignored = %{setup(env_path, terminal, &discord/2) | ignored?: fn _path -> false end}

    assert {:error, message} = Bot.DiscordSetup.run(not_ignored)
    assert message =~ "git does not ignore"
    refute FakeTerminal.output() =~ "Bot token"
  end

  @tag :tmp_dir
  test "names the bot Discord accepted the token for", %{tmp_dir: tmp_dir} do
    env_path = Path.join(tmp_dir, ".env")
    terminal = FakeTerminal.new([""], secrets: [@token])
    expected = "Discord accepted the token of the bot Janus."

    Bot.DiscordSetup.run(setup(env_path, terminal, &discord/2))

    assert FakeTerminal.output() =~ expected
  end

  @tag :tmp_dir
  test "tells where it wrote .env and how to run the bot with it", %{tmp_dir: tmp_dir} do
    env_path = Path.join(tmp_dir, ".env")
    terminal = FakeTerminal.new([""], secrets: [@token])
    load_command = "set -a; . ./.env; set +a"
    run_command = "mix run --no-halt"

    Bot.DiscordSetup.run(setup(env_path, terminal, &discord/2))

    output = FakeTerminal.output()
    assert output =~ "Wrote #{env_path}"
    assert output =~ load_command
    assert output =~ run_command
  end

  @tag :tmp_dir
  test "creates no .env when Discord rejects a new token", %{tmp_dir: tmp_dir} do
    env_path = Path.join(tmp_dir, ".env")
    terminal = FakeTerminal.new([], secrets: [@token])

    rejected = fn _url, _headers ->
      {:ok, 401, ~s({"message": "401: Unauthorized", "code": 0})}
    end

    assert {:error, _message} = Bot.DiscordSetup.run(setup(env_path, terminal, rejected))
    refute File.exists?(env_path)
  end

  @tag :tmp_dir
  test "never prints the token", %{tmp_dir: tmp_dir} do
    env_path = Path.join(tmp_dir, ".env")
    terminal = FakeTerminal.new([""], secrets: [@token])

    :ok = Bot.DiscordSetup.run(setup(env_path, terminal, &discord/2))

    refute FakeTerminal.output() =~ @token
  end

  # .env can exist and still be unreadable, for example when another user
  # owns it.
  @tag :tmp_dir
  test "stops when .env cannot be read", %{tmp_dir: tmp_dir} do
    env_path = Path.join(tmp_dir, ".env")
    File.mkdir!(env_path)
    terminal = FakeTerminal.new([], secrets: [@token])

    assert {:error, message} = Bot.DiscordSetup.run(setup(env_path, terminal, &discord/2))
    assert message =~ "Could not read #{env_path}"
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
