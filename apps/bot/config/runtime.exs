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

  # Nostrum reads no token of its own since 0.11: the bot hands it over
  # when it starts Nostrum's bot (Bot.Discord.Infrastructure.NostrumBot).
  config :bot, discord_bot_token: discord_bot_token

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
  # the generated client in packages/client_ex. In development it falls back
  # to where `mix phx.server` listens, as the web app does; anywhere else a
  # missing value is a deployment mistake.
  server_base_url =
    case {System.get_env("SERVER_BASE_URL"), config_env()} do
      {unset, :dev} when unset in [nil, ""] ->
        "http://localhost:4000"

      {unset, _env} when unset in [nil, ""] ->
        raise """
        environment variable SERVER_BASE_URL is missing.
        Set it to the server's base URL, for example http://server:4000
        (see apps/bot/README.md).
        """

      {url, _env} ->
        case URI.new(url) do
          # User information would be written into every failed ping's log
          # line, and the client appends the operation's path to the base
          # URL, behind a query or a fragment. No message here shows the
          # value, since it may hold a password.
          {:ok, %URI{scheme: scheme, host: host} = uri}
          when scheme in ["http", "https"] and host not in [nil, ""] and
                 (uri.userinfo != nil or uri.query != nil or uri.fragment != nil) ->
            raise """
            environment variable SERVER_BASE_URL must not contain user information, a query or a fragment.
            Set it to the server's scheme, host and port, and path if any,
            for example http://server:4000.
            """

          # URI.new/1 takes any port number, and the client would crash on
          # every ping. A URL without a port gets its scheme's default one.
          {:ok, %URI{scheme: scheme, host: host, port: port}}
          when scheme in ["http", "https"] and host not in [nil, ""] and port not in 1..65_535 ->
            raise """
            environment variable SERVER_BASE_URL must have a port from 1 to 65535.
            Set it to the server's scheme, host and port, and path if any,
            for example http://server:4000.
            """

          {:ok, %URI{scheme: scheme, host: host}}
          when scheme in ["http", "https"] and host not in [nil, ""] ->
            url

          _not_an_http_url ->
            raise """
            environment variable SERVER_BASE_URL must be an absolute http or https URL,
            for example http://server:4000.
            """
        end
    end

  config :bot, server_base_url: server_base_url

  # The bot's API token, which it sends to the server as a bearer token: the
  # server's BOT_API_TOKEN. In development it falls back to the server's
  # development default for BOT_API_TOKEN, so the two work together with
  # nothing set; anywhere else a missing value is a deployment mistake. It
  # must be at least 32 visible ASCII characters (0x21 to 0x7E), the rule the
  # server applies, so it cannot break the Authorization header. Outside
  # development it must not be either client's development default, which the
  # server refuses in production: a bot started with one would answer Down to
  # every ping. No message here shows the value.
  dev_server_api_token = "dev-only-bot-api-token-not-for-production"
  dev_web_api_token = "dev-only-web-api-token-not-for-production"

  server_api_token =
    case {System.get_env("SERVER_API_TOKEN"), config_env()} do
      {unset, :dev} when unset in [nil, ""] ->
        dev_server_api_token

      {unset, _env} when unset in [nil, ""] ->
        raise """
        environment variable SERVER_API_TOKEN is missing.
        Set it to the bot's API token, the server's BOT_API_TOKEN
        (see apps/bot/README.md).
        """

      {token, env}
      when env != :dev and (token == dev_server_api_token or token == dev_web_api_token) ->
        raise """
        environment variable SERVER_API_TOKEN must not be the development default
        of either client (the bot or the web app), which the server refuses in production.
        Set it to the bot's API token, the server's BOT_API_TOKEN
        (see apps/bot/README.md).
        """

      {token, _env} when byte_size(token) < 32 ->
        raise """
        environment variable SERVER_API_TOKEN must be at least 32 characters long.
        Set it to the bot's API token, the server's BOT_API_TOKEN
        (see apps/bot/README.md).
        """

      {token, _env} ->
        unless String.match?(token, ~r/\A[\x21-\x7E]+\z/) do
          raise """
          environment variable SERVER_API_TOKEN must hold visible ASCII characters only
          (no spaces, control characters or newlines).
          Set it to the bot's API token, the server's BOT_API_TOKEN
          (see apps/bot/README.md).
          """
        end

        token
    end

  config :bot, server_api_token: server_api_token
end
