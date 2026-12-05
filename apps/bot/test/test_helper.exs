# Stand-ins for the ports and adapters the consumer reaches through the
# application environment (see config/config.exs).
Mox.defmock(Bot.ServerMock, for: Bot.Discord.Application.Server)

ExUnit.start()
