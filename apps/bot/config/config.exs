import Config

config :nostrum,
  # READY and the guild events need only the guilds intent.
  gateway_intents: [:guilds],
  # The bot does not use voice, so Nostrum need not look for its executables.
  ffmpeg: nil,
  youtubedl: nil,
  streamlink: nil

config :bot, connect_to_discord: config_env() != :test

# The adapters the Discord consumer reaches the outside world through: the
# server port and Discord's REST API. Nostrum calls the consumer without
# arguments, in a new process for each event, so they cannot be passed to it
# and are wired here. The tests replace both with the mocks defined in
# test/test_helper.exs.
if config_env() == :test do
  config :bot, server: Bot.ServerMock, discord_api: Bot.DiscordApiMock

  # config/runtime.exs reads nothing in tests, so the API token the server
  # client sends is fixed here, never taken from the environment.
  config :bot, server_api_token: "test-bot-api-token-0123456789abcdef"
else
  config :bot,
    server: Bot.Discord.Infrastructure.ServerClient,
    discord_api: Bot.Discord.Infrastructure.NostrumApi
end
