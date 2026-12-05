import Config

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# ## Using releases
#
# The release is named server. Enable the HTTP server by passing
# PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/server start
#
# The bin/server script that `mix phx.gen.release` generates is left out:
# it would overwrite the release's own bin/server, which also runs
# `bin/server eval "Server.Release.migrate()"`.
if System.get_env("PHX_SERVER") do
  config :janus_server, ServerWeb.Endpoint, server: true
end

config :janus_server, ServerWeb.Endpoint,
  http: [port: String.to_integer(System.get_env("PORT", "4000"))]

# Each client's API token, which ServerWeb.RequireApiToken checks on every
# request under /api: the bot's from BOT_API_TOKEN, the web app's from
# WEB_API_TOKEN. Production requires both. Development falls back to the
# defaults the bot and the web app send when their SERVER_API_TOKEN is unset,
# so the three apps work together with nothing set. The test environment
# sets fixed tokens in config/test.exs. No message below shows a value.
api_token_dev_defaults = [
  bot: "dev-only-bot-api-token-not-for-production",
  web: "dev-only-web-api-token-not-for-production"
]

api_token_hint = "Generate one with: openssl rand -hex 32 (see apps/server/README.md)"

# The shape every client's token must have, wherever it is checked: at least
# 32 characters, all visible ASCII (0x21 to 0x7E), so it cannot break the
# Authorization header or inject another header into the request.
checked_api_token = fn variable, token ->
  cond do
    byte_size(token) < 32 ->
      raise """
      environment variable #{variable} must be at least 32 characters long.
      #{api_token_hint}
      """

    not String.match?(token, ~r/\A[\x21-\x7E]+\z/) ->
      raise """
      environment variable #{variable} must hold visible ASCII characters only
      (no spaces, control characters or newlines).
      #{api_token_hint}
      """

    true ->
      token
  end
end

if config_env() == :dev do
  dev_api_token = fn variable, client ->
    case System.get_env(variable) do
      unset when unset in [nil, ""] -> Keyword.fetch!(api_token_dev_defaults, client)
      token -> checked_api_token.(variable, token)
    end
  end

  config :janus_server, :api_tokens,
    bot: dev_api_token.("BOT_API_TOKEN", :bot),
    web: dev_api_token.("WEB_API_TOKEN", :web)
end

if config_env() == :prod do
  database_url =
    System.get_env("DATABASE_URL") ||
      raise """
      environment variable DATABASE_URL is missing.
      For example: ecto://USER:PASS@HOST/DATABASE
      """

  maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []

  config :janus_server, Server.Repo,
    # ssl: true,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10"),
    # For machines with several cores, consider starting multiple pools of `pool_size`
    # pool_count: 4,
    socket_options: maybe_ipv6

  # The secret key base is used to sign/encrypt cookies and other secrets.
  # A default value is used in config/dev.exs and config/test.exs but you
  # want to use a different value for prod and you most likely don't want
  # to check this value into version control, so we use an environment
  # variable instead.
  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      You can generate one by calling: mix phx.gen.secret
      """

  # The public hostname. force_ssl redirects plain HTTP requests to it, so
  # there is no default to fall back to.
  host =
    System.get_env("PHX_HOST") ||
      raise """
      environment variable PHX_HOST is missing.
      Set it to the server's public hostname, for example: janus-api.example.com
      """

  config :janus_server, ServerWeb.Endpoint,
    url: [host: host, port: 443, scheme: "https"],
    http: [
      # Every IPv4 address, not the IPv6 wildcard the generator binds. IPv4
      # is all the server needs: Coolify's proxy and the other containers
      # reach it over the Docker network's IPv4. Binding the IPv6 wildcard
      # fails with :eafnosupport on a host whose kernel has no IPv6 support,
      # and the release would not start there.
      ip: {0, 0, 0, 0}
    ],
    secret_key_base: secret_key_base

  # Either client's development default is refused in either variable: both
  # are in the repository, so a production token equal to one, even pasted
  # into the other client's field, lets anyone call the server.
  dev_default_tokens = Keyword.values(api_token_dev_defaults)

  prod_api_token = fn variable ->
    token = System.get_env(variable)

    cond do
      token in [nil, ""] ->
        raise """
        environment variable #{variable} is missing.
        #{api_token_hint}
        """

      token in dev_default_tokens ->
        raise """
        environment variable #{variable} must not be a development default,
        which is in the repository.
        #{api_token_hint}
        """

      true ->
        checked_api_token.(variable, token)
    end
  end

  bot_api_token = prod_api_token.("BOT_API_TOKEN")
  web_api_token = prod_api_token.("WEB_API_TOKEN")

  if bot_api_token == web_api_token do
    raise """
    environment variables BOT_API_TOKEN and WEB_API_TOKEN must differ, so that
    one client's token can be revoked without the other's.
    """
  end

  config :janus_server, :api_tokens, bot: bot_api_token, web: web_api_token

  # No `https` listener: Coolify's proxy terminates TLS and forwards plain
  # HTTP, and config/prod.exs sets the redirect to HTTPS and HSTS.
end
