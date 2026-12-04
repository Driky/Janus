import Config

# Force using SSL in production. This also sets the "strict-security-transport" header,
# known as HSTS. The container health check calls /health over plain HTTP from inside
# the container, so that path is excluded and never redirected.
# Note `:force_ssl` is required to be set at compile-time.
config :janus_server, ServerWeb.Endpoint,
  force_ssl: [
    rewrite_on: [:x_forwarded_proto],
    exclude: [
      paths: ["/health"],
      hosts: ["localhost", "127.0.0.1"]
    ]
  ]

# Do not print debug messages in production
config :logger, level: :info

# Runtime production configuration, including reading
# of environment variables, is done on config/runtime.exs.
