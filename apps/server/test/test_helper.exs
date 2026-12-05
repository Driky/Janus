# Stands in for the Identity context's repository in its use case tests.
Mox.defmock(Server.Identity.PersonRepositoryMock, for: Server.Identity.Domain.PersonRepository)

# Stands in for the Discord Integration context's repository in its use case
# tests.
Mox.defmock(Server.DiscordIntegration.ServerSettingsRepositoryMock,
  for: Server.DiscordIntegration.Domain.ServerSettingsRepository
)

ExUnit.start()
Ecto.Adapters.SQL.Sandbox.mode(Server.Repo, :manual)
