import Config

config :nostrum,
  # READY and the guild events need only the guilds intent.
  gateway_intents: [:guilds],
  # The bot does not use voice, so Nostrum need not look for its executables.
  ffmpeg: nil,
  youtubedl: nil,
  streamlink: nil

config :bot, connect_to_discord: config_env() != :test

# The file that says the bot is connected to Discord's gateway, which the
# container's health check reads (see "Health check" in the README), and how
# often it is refreshed, in milliseconds. It lives in /tmp because the
# release in the image belongs to root and the bot's user cannot write
# there. The health check counts a file older than 60 seconds as stale, so
# the interval stays well under that.
config :bot, :health_file,
  path: "/tmp/janus-bot-healthy",
  interval: :timer.seconds(10)

# How long, in milliseconds, ActingMember waits for Discord's REST API to
# answer when it fetches a guild its cache does not hold, before the member
# counts as no server admin. Nostrum queues the call behind Discord's rate
# limits with no time limit of its own. The tests wait less, to stay fast.
config :bot,
  guild_fetch_timeout_ms: if(config_env() == :test, do: 200, else: :timer.seconds(2))

# The adapters the Discord consumer reaches the outside world through: the
# server port and Discord's REST API. Nostrum calls the consumer without
# arguments, in a new process for each event, so they cannot be passed to it
# and are wired here. The tests replace both with the mocks defined in
# test/test_helper.exs. gateway_sessions is what the health file process
# reads the shard sessions through; Bot.Application hands it over when it
# starts that process, which it does only outside tests.
if config_env() == :test do
  config :bot,
    server: Bot.ServerMock,
    discord_api: Bot.DiscordApiMock,
    gateway_sessions: Bot.GatewaySessionsMock

  # config/runtime.exs reads nothing in tests, so the API token the server
  # client sends is fixed here, never taken from the environment.
  config :bot, server_api_token: "test-bot-api-token-0123456789abcdef"
else
  config :bot,
    server: Bot.Discord.Infrastructure.ServerClient,
    discord_api: Bot.Discord.Infrastructure.NostrumApi,
    gateway_sessions: Bot.Discord.Infrastructure.NostrumGatewaySessions
end
