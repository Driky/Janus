# Stands in for the Identity context's repository in its use case tests.
Mox.defmock(Server.Identity.PersonRepositoryMock, for: Server.Identity.Domain.PersonRepository)

ExUnit.start()
Ecto.Adapters.SQL.Sandbox.mode(Server.Repo, :manual)
