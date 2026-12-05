import Config

# Redirects plain HTTP to HTTPS and sets the Strict-Transport-Security header
# (HSTS) on HTTPS responses. Coolify's proxy terminates TLS and tells the
# scheme the client used in X-Forwarded-Proto (set by Traefik, or by
# Cloudflare for requests from its ranges), which rewrite_on reads, so a
# public request over HTTP is redirected. Two kinds of request are left
# alone: the container health check, which calls /health over plain HTTP from
# inside the container, and requests from the container network (the web app
# and the bot call http://server:4000 directly), which never pass the proxy
# and so carry no X-Forwarded-Proto header (see ServerWeb.ForceSSL).
# A missing header is trusted to mean "internal", which holds only while the
# proxy is the one way in from outside: never publish the server's port (no
# Coolify port mapping), and keep Coolify's Traefik on 2.11.9, 3.1.3 or
# later, which fix CVE-2024-45410 (a client could have Traefik drop the
# X-Forwarded headers by listing them in its Connection header).
# test/server_web/force_ssl_test.exs runs these options through Plug.SSL.
# Note `:force_ssl` is required to be set at compile-time.
config :janus_server, ServerWeb.Endpoint,
  force_ssl: [
    rewrite_on: [:x_forwarded_proto],
    exclude: [
      paths: ["/health"],
      conn: {ServerWeb.ForceSSL, :direct_request?, []}
    ]
  ]

# Do not print debug messages in production
config :logger, level: :info

# Runtime production configuration, including reading
# of environment variables, is done on config/runtime.exs.
