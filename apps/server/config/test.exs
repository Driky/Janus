import Config

# Configure your database. Its name, one per checkout and test partition, is
# set in config.exs.
config :janus_server, Server.Repo,
  username: "postgres",
  password: "postgres",
  hostname: "localhost",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :janus_server, ServerWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "feKt4q6PoDh8DPx6odoba695PQ8358zNgzJl+BWEtsIskid0qWBG7tLRyDUSuk6i",
  server: false

# Short poll and keep-alive intervals, so the tests that hold a real
# connection to the domain event stream see both quickly.
config :janus_server, ServerWeb.DomainEventStream, poll_interval: 200, keep_alive_interval: 100

# The tests run the outbox's retention themselves, with the options they
# need: a run of the application's own would delete their rows.
config :janus_server, Server.DomainEvents.Retention, enabled: false

# The tests retry the frozen Events themselves: a run of the
# application's own would retry theirs.
config :janus_server, Server.DomainEvents.FrozenEventRetries, enabled: false

# The tests mark events as took place themselves, at the instant they
# need: a run of the application's own would mark their events.
config :janus_server, Server.EventPlanning.Infrastructure.TookPlaceScheduler, enabled: false

# The tests archive events themselves, at the instant they need: a run of
# the application's own would archive their events.
config :janus_server, Server.EventPlanning.Infrastructure.ArchivingScheduler, enabled: false

# The tests close date polls at their deadline themselves, at the instant
# they need: a run of the application's own would close their polls.
config :janus_server, Server.EventPlanning.Infrastructure.PollDeadlineScheduler, enabled: false

# The tests bump date polls themselves, at the instant they need: a run of
# the application's own would bump their polls.
config :janus_server, Server.EventPlanning.Infrastructure.PollBumpScheduler, enabled: false

# The API tokens of the two clients, fixed so tests never read them from the
# environment.
config :janus_server, :api_tokens,
  bot: "test-bot-api-token-0123456789abcdef",
  web: "test-web-api-token-0123456789abcdef"

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true
