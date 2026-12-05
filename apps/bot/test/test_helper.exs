# Stand-ins for the ports and adapters the consumer reaches through the
# application environment (see config/config.exs), for the gateway
# sessions the health file process reads, and for a button's handler, which
# the button router's tests put in its route table.
Mox.defmock(Bot.ServerMock, for: Bot.Discord.Application.Server)
Mox.defmock(Bot.DiscordApiMock, for: Bot.Discord.Infrastructure.DiscordApi)
Mox.defmock(Bot.GatewaySessionsMock, for: Bot.Discord.Infrastructure.GatewaySessions)
Mox.defmock(Bot.ButtonHandlerMock, for: Bot.Discord.Infrastructure.ButtonHandler)

ExUnit.start()
