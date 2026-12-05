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

  host = System.get_env("PHX_HOST") || "example.com"

  # The address the endpoint listens on. The default, ::, accepts IPv6 and,
  # on Linux, IPv4 too (dual stack). Set BIND_ADDRESS=0.0.0.0 in a container
  # whose kernel has IPv6 turned off, where binding :: fails at boot with
  # eafnosupport. See apps/server/README.md, "Bind address".
  bind_address = System.get_env("BIND_ADDRESS", "::")

  bind_ip =
    case :inet.parse_address(String.to_charlist(bind_address)) do
      {:ok, ip} ->
        ip

      {:error, :einval} ->
        raise """
        environment variable BIND_ADDRESS is not an IP address: #{inspect(bind_address)}.
        Use :: (IPv6 and IPv4, the default) or 0.0.0.0 (IPv4 only).
        """
    end

  config :janus_server, ServerWeb.Endpoint,
    url: [host: host, port: 443, scheme: "https"],
    http: [ip: bind_ip],
    secret_key_base: secret_key_base

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :janus_server, ServerWeb.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: System.get_env("SOME_APP_SSL_KEY_PATH"),
  #         certfile: System.get_env("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://plug.hexdocs.pm/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :janus_server, ServerWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.
end
