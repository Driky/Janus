import Config

config :nostrum,
  # READY and the guild events need only the guilds intent.
  gateway_intents: [:guilds],
  # The bot does not use voice, so Nostrum need not look for its executables.
  ffmpeg: nil,
  youtubedl: nil,
  streamlink: nil

config :bot, connect_to_discord: config_env() != :test
