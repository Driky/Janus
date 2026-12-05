# Stand-ins for the ports and adapters the consumer reaches through the
# application environment (see config/config.exs), for the gateway
# sessions the health file process reads, and for two buttons' handlers,
# which the button router's tests put in its route table.
Mox.defmock(Bot.ServerMock, for: Bot.Discord.Application.Server)
Mox.defmock(Bot.ForumsMock, for: Bot.Discord.Application.Forums)
Mox.defmock(Bot.ForumPostsMock, for: Bot.Discord.Application.ForumPosts)
Mox.defmock(Bot.DiscordApiMock, for: Bot.Discord.Infrastructure.DiscordApi)
Mox.defmock(Bot.GatewaySessionsMock, for: Bot.Discord.Infrastructure.GatewaySessions)
Mox.defmock(Bot.ButtonHandlerMock, for: Bot.Discord.Infrastructure.ButtonHandler)
Mox.defmock(Bot.OtherButtonHandlerMock, for: Bot.Discord.Infrastructure.ButtonHandler)

# Two handlers of the domain events the server streams, which the
# dispatcher's and the event stream's tests configure.
Mox.defmock(Bot.DomainEventHandlerMock, for: Bot.Discord.Infrastructure.DomainEventHandler)
Mox.defmock(Bot.OtherDomainEventHandlerMock, for: Bot.Discord.Infrastructure.DomainEventHandler)

ExUnit.start()
