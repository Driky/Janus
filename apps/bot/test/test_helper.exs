# Stand-ins for the ports and adapters the consumer reaches through the
# application environment (see config/config.exs), for the gateway
# sessions the health file process reads, for two buttons' handlers,
# which the button router's tests put in its route table, for a slash
# command's handler, which the interaction handling's tests run, and for a
# form's handler, which the form router's tests put in its route table.
Mox.defmock(Bot.ServerMock, for: Bot.Discord.Application.Server)
Mox.defmock(Bot.ForumsMock, for: Bot.Discord.Application.Forums)
Mox.defmock(Bot.ForumPostsMock, for: Bot.Discord.Application.ForumPosts)
Mox.defmock(Bot.PostMessagesMock, for: Bot.Discord.Application.PostMessages)
Mox.defmock(Bot.DirectMessagesMock, for: Bot.Discord.Application.DirectMessages)
Mox.defmock(Bot.DiscordApiMock, for: Bot.Discord.Infrastructure.DiscordApi)
Mox.defmock(Bot.GatewaySessionsMock, for: Bot.Discord.Infrastructure.GatewaySessions)
Mox.defmock(Bot.ButtonHandlerMock, for: Bot.Discord.Infrastructure.ButtonHandler)
Mox.defmock(Bot.OtherButtonHandlerMock, for: Bot.Discord.Infrastructure.ButtonHandler)
Mox.defmock(Bot.CommandHandlerMock, for: Bot.Discord.Infrastructure.CommandHandler)
Mox.defmock(Bot.ModalHandlerMock, for: Bot.Discord.Infrastructure.ModalHandler)

# Handlers of the domain events the server streams, which the dispatcher's
# and the domain event stream's tests configure: two that are not
# critical, since they leave the optional critical?/0 out, as a handler
# that converges does, and one that a test marks critical by stubbing it.
Mox.defmock(Bot.DomainEventHandlerMock,
  for: Bot.Discord.Infrastructure.DomainEventHandler,
  skip_optional_callbacks: true
)

Mox.defmock(Bot.OtherDomainEventHandlerMock,
  for: Bot.Discord.Infrastructure.DomainEventHandler,
  skip_optional_callbacks: true
)

Mox.defmock(Bot.CriticalDomainEventHandlerMock,
  for: Bot.Discord.Infrastructure.DomainEventHandler
)

# The server's keeping of the domain event stream's checkpoint, which the
# domain event stream's tests configure.
Mox.defmock(Bot.StreamCheckpointsMock, for: Bot.Discord.Infrastructure.StreamCheckpoints)

# The server's counting of the domain event stream's crashes and its parked
# stream messages, which the domain event stream's tests configure.
Mox.defmock(Bot.ParkedStreamMessagesMock, for: Bot.Discord.Infrastructure.ParkedStreamMessages)

# The server's freezing of an Event and holding back of its stream
# messages, which the domain event stream's tests configure.
Mox.defmock(Bot.FrozenEventsMock, for: Bot.Discord.Infrastructure.FrozenEvents)

# Every test module that uses these mocks states its Mox mode in its first
# setup, `setup :set_mox_private` or `setup :set_mox_global`, never relying
# on the mode it finds. A module in global mode leaves Mox global, owned by
# its last test's process, until Mox sees that process go down, and ExUnit
# can start the next module's tests before then: a stub there would raise
# because Mox is in global mode. mox_mode_test.exs fails on a module that
# does not.

# An assert_receive waits for a message that must come, and returns as
# soon as it does: its timeout only bounds how long a failing test
# waits. ExUnit's 100 ms is shorter than a busy machine can stall a
# process that is about to send, so a passing test failed now and then.
# A refute_receive keeps its 100 ms: that wait is part of what it checks.
ExUnit.start(assert_receive_timeout: 5_000)
