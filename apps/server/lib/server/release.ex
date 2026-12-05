defmodule Server.Release do
  @moduledoc """
  Database tasks for the release, which has no Mix. Run them with
  `bin/server eval`, for example the migrations Coolify runs as the
  pre-deploy command:

      bin/server eval "Server.Release.migrate()"

  Both functions raise when the database cannot be reached or a migration
  fails, so `bin/server eval` exits non-zero and Coolify aborts the deploy.
  """
  @app :janus_server

  @doc """
  Runs the pending migrations of every repo in the `:ecto_repos` setting.
  """
  @spec migrate() :: [[integer()]]
  def migrate do
    load_app()

    for repo <- repos() do
      {:ok, versions, _started} =
        Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :up, all: true))

      versions
    end
  end

  @doc """
  Reverts the migrations of `repo` down to `version`, that one included.
  """
  @spec rollback(module(), integer()) :: [integer()]
  def rollback(repo, version) do
    load_app()

    {:ok, versions, _started} =
      Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :down, to: version))

    versions
  end

  defp repos do
    Application.fetch_env!(@app, :ecto_repos)
  end

  defp load_app do
    # Many platforms require SSL when connecting to the database
    {:ok, _started} = Application.ensure_all_started(:ssl)
    :ok = Application.ensure_loaded(@app)
  end
end
