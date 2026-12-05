defmodule Server.ReleaseTestRepo do
  @moduledoc """
  A repo for the `Server.Release` tests, configured by each test to use a
  throwaway database and a migrations folder of its own.

  `Server.Release` migrates every repo listed in `:ecto_repos`, starting
  each with `Ecto.Migrator.with_repo/2`. `Server.Repo` is already running
  inside the SQL sandbox, so the migrator would reuse its pool and its
  sandboxed connections; a repo of its own, started and stopped by the
  migrator, runs migrations the way the release does.
  """

  # Test support, so its checks are off like the other case templates.
  use Boundary, top_level?: true, check: [in: false, out: false]

  use Ecto.Repo,
    otp_app: :janus_server,
    adapter: Ecto.Adapters.Postgres
end
