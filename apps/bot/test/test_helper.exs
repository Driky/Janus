# Stand-ins for the ports and adapters the consumer reaches through the
# application environment (see config/config.exs), and for the gateway
# sessions the health file process reads.
Mox.defmock(Bot.ServerMock, for: Bot.Discord.Application.Server)
Mox.defmock(Bot.DiscordApiMock, for: Bot.Discord.Infrastructure.DiscordApi)
Mox.defmock(Bot.GatewaySessionsMock, for: Bot.Discord.Infrastructure.GatewaySessions)

ExUnit.start()
