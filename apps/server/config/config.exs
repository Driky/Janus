# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :janus_server,
  namespace: Server,
  ecto_repos: [Server.Repo],
  generators: [timestamp_type: :utc_datetime, binary_id: true]

# The dev and test databases, one pair per checkout of the repository (a
# clone or a git worktree). Every checkout uses the one Postgres of
# compose.yaml, so with shared names a branch's migrations would change the
# schema that other branches test against, and two pushes at once would race
# to create and migrate it. Each name carries the checkout folder's name,
# shortened, and a hash of the checkout's full path, so two clones in folders
# of the same name still differ: for example janus_test_janus_1a2b3c4d. The
# MIX_TEST_PARTITION environment variable, which tells `mix test --partitions`
# which partition to run, adds _p and its number to the test database's name,
# so partitions running at once do not share one either.
if config_env() in [:dev, :test] do
  env = config_env()
  checkout = Path.expand("../../..", __DIR__)

  folder =
    checkout
    |> Path.basename()
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9]+/, "_")
    |> String.slice(0, 20)
    |> String.trim("_")

  path_hash =
    :sha256 |> :crypto.hash(checkout) |> Base.encode16(case: :lower) |> binary_part(0, 8)

  partition =
    case {env, System.get_env("MIX_TEST_PARTITION", "")} do
      {:test, number} when number != "" -> "_p#{number}"
      _no_partition -> ""
    end

  config :janus_server, Server.Repo, database: "janus_#{env}_#{folder}_#{path_hash}#{partition}"
end

# The retention of the outbox (Server.DomainEvents.Retention), in
# milliseconds unless said otherwise:
# - window: how long a row is kept at least; a row older than that goes
#   once every consumer with a checkpoint has read it;
# - interval: the time between two runs;
# - first_run: the time from the server's start to the first run, so a
#   server that keeps restarting does not run it on every start;
# - batch_size: the most rows one delete statement takes, in rows.
config :janus_server, Server.DomainEvents.Retention,
  enabled: true,
  window: :timer.hours(24 * 30),
  interval: :timer.hours(1),
  first_run: :timer.minutes(1),
  batch_size: 10_000

# The scheduler's marking of the scheduled events whose end has passed as
# took place (Server.EventPlanning.Infrastructure.TookPlaceScheduler), in
# milliseconds unless said otherwise:
# - interval: the time between two runs, so an event is marked within a
#   minute of its end;
# - first_run: the time from the server's start to the first run, so an
#   event whose end passed while the server was down is marked soon after;
# - batch_size: the most events one read takes, in events.
config :janus_server, Server.EventPlanning.Infrastructure.TookPlaceScheduler,
  enabled: true,
  interval: :timer.minutes(1),
  first_run: :timer.seconds(10),
  batch_size: 100

# The scheduler's archiving of the events that took place whose archiving
# delay has passed (Server.EventPlanning.Infrastructure.ArchivingScheduler),
# in milliseconds unless said otherwise:
# - archive_after: the archiving delay, counted from the instant an event
#   was marked as took place, which leaves room to record its remaining
#   expenses before it is Done and its post closed;
# - interval: the time between two runs, so an event is archived within a
#   minute of its delay passing;
# - first_run: the time from the server's start to the first run, so an
#   event whose delay passed while the server was down is archived soon
#   after; the same as the took place scheduler's, since neither waits for
#   the other (an event marked at a start is not due for two days);
# - batch_size: the most events one read takes, in events.
config :janus_server, Server.EventPlanning.Infrastructure.ArchivingScheduler,
  enabled: true,
  interval: :timer.minutes(1),
  first_run: :timer.seconds(10),
  batch_size: 100,
  archive_after: :timer.hours(48)

# The scheduler's closing of the open date polls whose deadline has passed
# (Server.EventPlanning.Infrastructure.PollDeadlineScheduler), in
# milliseconds unless said otherwise:
# - interval: the time between two runs, so a poll is closed, and votes
#   refused, within a minute of its deadline;
# - first_run: the time from the server's start to the first run, so a
#   poll whose deadline passed while the server was down is closed soon
#   after;
# - batch_size: the most polls one read takes, in polls.
config :janus_server, Server.EventPlanning.Infrastructure.PollDeadlineScheduler,
  enabled: true,
  interval: :timer.minutes(1),
  first_run: :timer.seconds(10),
  batch_size: 100

# The scheduler's bumping of the open date polls a bump is due for
# (Server.EventPlanning.Infrastructure.PollBumpScheduler), in milliseconds
# unless said otherwise:
# - interval: the time between two runs, so a bump is recorded within a
#   minute of its instant; far below the hour after which a missed bump is
#   skipped (Server.EventPlanning.Domain.DatePoll);
# - first_run: the time from the server's start to the first run, so a
#   bump that came due while the server was down is recorded soon after;
# - batch_size: the most polls one read takes, in polls.
config :janus_server, Server.EventPlanning.Infrastructure.PollBumpScheduler,
  enabled: true,
  interval: :timer.minutes(1),
  first_run: :timer.seconds(10),
  batch_size: 100

# How many crashes in a row of a consumer's stream process at one stream
# message park it (Server.DomainEvents.StreamCrashes): the consumer then
# moves past it, and a Janus admin lists, replays or dismisses it.
config :janus_server, Server.DomainEvents.StreamCrashes, park_after_crashes: 3

# The schedule of the retries of a frozen Event's head, and the alert of
# the Janus admin (Server.DomainEvents.FrozenEvents), in milliseconds.
# The bound they keep: the Janus admin hears of a freeze after a critical
# failure within 15 minutes, and no two retries are more than 15 minutes
# apart. Each setting below, plus the retry job's interval (5 seconds),
# must stay under 15 minutes for that; nothing checks it at boot.
# - first_retry_delay: the first retry this long after the freeze; each
#   failed retry doubles the delay to the next: 30 s, then 1, 2, 4 and 8
#   minutes, then max_retry_delay;
# - max_retry_delay: the longest delay between two retries, which go on
#   without a limit on their count for as long as the Event stays frozen;
#   10 minutes, counted from a failed replay's outcome, so the next retry
#   comes at most 10 minutes and 5 seconds after it; from the replay's
#   send, the gap also holds the time the bot took to handle and report
#   it, which its handler timeout (15 seconds) bounds;
# - alert_after: how long a freeze has been a critical failure when the
#   retry job alerts the Janus admin, once per frozen Event, whatever the
#   retries did: 10 minutes, so the alert lands within 10 minutes and 5
#   seconds; the 5 minutes left to the bound absorb a run delayed by the
#   database away for a moment and the latency of the log or metrics
#   pipeline, and a failure that passes within minutes (the retries at
#   30 s, 1, 2 and 4 minutes, the fourth 7.5 minutes in) alerts nobody;
# - stuck_replay_timeout: how long a head's replay sent may go without an
#   outcome (the consumer stopped while it handled it) before the retry job
#   asks for it again; 10 minutes, also a gap under the bound;
# - repeated_failure_log_interval: how often the retry job logs again the
#   retry or alert of a frozen record that keeps failing with the same
#   error, as one short line without the stack trace; a failure with an
#   error it holds no entry of is logged in full, and at each failure the
#   job forgets its other errors whose last failure is this old or more,
#   so it holds at most the errors that failed within this interval,
#   except after the wall clock stepped back: an error whose last failure
#   is after the run's now is kept until the clock reaches it plus this.
#   10 minutes, as max_retry_delay: a retry failing at every run, 5
#   seconds apart, logs one short line per 10 minutes rather than 120
#   stack traces, which would bury the Janus admin's alert. It holds no
#   part of the bound.
config :janus_server, Server.DomainEvents.FrozenEvents,
  first_retry_delay: :timer.seconds(30),
  max_retry_delay: :timer.minutes(10),
  alert_after: :timer.minutes(10),
  stuck_replay_timeout: :timer.minutes(10),
  repeated_failure_log_interval: :timer.minutes(10)

# The retry job of the frozen Events (Server.DomainEvents.FrozenEventRetries):
# - interval: the time between two runs, in milliseconds.
config :janus_server, Server.DomainEvents.FrozenEventRetries,
  enabled: true,
  interval: :timer.seconds(5)

# Where Server.DomainEvents.ParkedStreamMessages learns which domain event
# types the stream sends, so that it never replays any other: a module
# whose types/0 lists them, the DomainEvent schema of the API. Wired here,
# since the domain events platform cannot depend on ServerWeb.
config :janus_server, Server.DomainEvents.ParkedStreamMessages,
  stream_types: ServerWeb.Schemas.DomainEvent

# Configure the endpoint
config :janus_server, ServerWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [json: ServerWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: Server.PubSub

# The request parameters Phoenix logs at debug, with these filtered:
# Phoenix's default, a password, and findEventsByName's name, what a member
# types in /event view, on each keystroke.
config :phoenix, :filter_parameters, ["password", "name"]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  # api_client is set by ServerWeb.RequireApiToken: which client called.
  metadata: [:request_id, :api_client]

# The domain event stream's media type, so the router's `accepts` can
# negotiate it like JSON. MIME reads this when it compiles, and Mix recompiles
# it when the setting changes.
config :mime, :types, %{"text/event-stream" => ["event-stream"]}

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# The IANA time zone database DateTime reads, in every environment and in
# the release: an event starts at a wall-clock time in its organizer's
# zone. Tz compiles its data in and never updates it at runtime.
config :elixir, :time_zone_database, Tz.TimeZoneDatabase

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
