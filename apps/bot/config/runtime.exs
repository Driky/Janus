import Config

# Secrets and per-deployment settings come from the environment, never from the
# repository. Tests do not connect to Discord, so they need none of them.
if config_env() != :test do
  discord_bot_token =
    case System.get_env("DISCORD_BOT_TOKEN") do
      unset when unset in [nil, ""] ->
        raise """
        environment variable DISCORD_BOT_TOKEN is missing.
        Set it to the bot token from the Bot tab of the application in the
        Discord Developer Portal (see apps/bot/README.md).
        """

      token ->
        token
    end

  config :nostrum, token: discord_bot_token

  # Optional: the guild a developer tests the bot in. When set, the bot logs
  # whether it reached that guild.
  case System.get_env("DISCORD_TEST_GUILD_ID") do
    unset when unset in [nil, ""] ->
      :ok

    raw_guild_id ->
      case Integer.parse(raw_guild_id) do
        {guild_id, ""} when guild_id > 0 ->
          config :bot, test_guild_id: guild_id

        _not_a_guild_id ->
          raise """
          environment variable DISCORD_TEST_GUILD_ID must be a Discord guild ID
          (digits only), got: #{inspect(raw_guild_id)}
          """
      end
  end

  # The server's base URL. The bot reaches the server only over HTTP, through
  # the generated client in packages/client_ex.
  server_base_url =
    case System.get_env("SERVER_BASE_URL") do
      unset when unset in [nil, ""] ->
        raise """
        environment variable SERVER_BASE_URL is missing.
        Set it to the server's base URL, for example http://server:4000
        (see apps/bot/README.md).
        """

      url ->
        url
    end

  config :bot, server_base_url: server_base_url
end
