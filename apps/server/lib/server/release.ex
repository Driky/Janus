defmodule Server.Release do
  @moduledoc """
  Database tasks for the release, which has no Mix. Run them with
  `bin/server eval`, for example the migrations the image runs before it
  starts the server:

      bin/server eval "Server.Release.migrate()"

  Every function raises when the database cannot be reached, and
  `migrate/0` and `rollback/2` when a migration fails, so `bin/server eval`
  exits non-zero. The image's start command
  then stops before the server starts, the new container never turns
  healthy, and Coolify keeps the old one serving.

  The migrations run in the new container, not as Coolify's pre-deployment
  command: Coolify runs that command with `docker exec` in the container
  already serving, so it would run the previous image's migrations, or
  none on the first deploy (see "Deployment" in the server's README).

  Several containers starting at once would each migrate; Ecto's migration
  lock (by default, `LOCK TABLE schema_migrations` inside the migration's
  transaction) makes them take turns. The server runs one replica.
  """
  alias Server.DomainEvents
  alias Server.DomainEvents.ConsumerPositions

  require Logger

  @app :janus_server

  @doc """
  Runs the pending migrations of every repo in the `:ecto_repos` setting,
  then adopts the outbox rows a restore brought from another database
  (`Server.DomainEvents.adopt_restored_rows/0`), which changes nothing on
  every start but the first after such a restore.
  """
  @spec migrate() :: [[integer()]]
  def migrate do
    load_app()

    versions =
      for repo <- repos() do
        {:ok, versions, _started} =
          Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :up, all: true))

        versions
      end

    :ok = adopt_restored_rows()
    versions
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

  @doc """
  Clears the stream checkpoint of every consumer of the outbox, so that
  each reads the stream from the start of the outbox the next time it
  starts, and returns the consumers it cleared, in name order:

      bin/server eval "Server.Release.reset_consumer_positions()"

  Run it after restoring the database, with the bot stopped (a running bot
  would save the position it holds in memory again), and start the bot
  right after it: a consumer without a checkpoint holds nothing back from
  retention. Run it too when rolling forward again from a rollback to a
  version that read the outbox by sequence, on the new server, since no
  such version has this function. See "Backups and restore" and "Rolling
  back past the checkpoints" in the server's README.
  """
  @spec reset_consumer_positions() :: [String.t()]
  def reset_consumer_positions, do: reset_with(&ConsumerPositions.reset_all/0)

  @doc """
  Clears the stream checkpoint of `consumer` alone, and returns `[consumer]`,
  or `[]` when it had none:

      bin/server eval 'Server.Release.reset_consumer_positions("web")'

  Run it for a consumer that is gone for good: its checkpoint holds back
  the retention of the outbox (`Server.DomainEvents.Retention`), which
  never deletes a row a consumer with a checkpoint has not read.
  """
  @spec reset_consumer_positions(String.t()) :: [String.t()]
  def reset_consumer_positions(consumer) when is_binary(consumer),
    do: reset_with(fn -> ConsumerPositions.reset(consumer) end)

  defp reset_with(reset) do
    load_app()
    {:ok, cleared, _started} = Ecto.Migrator.with_repo(Server.Repo, fn _repo -> reset.() end)
    log_cleared(cleared)
    cleared
  end

  defp log_cleared([]), do: Logger.info("no consumer had a stream checkpoint to clear")

  defp log_cleared(cleared) do
    Logger.info(
      "cleared the stream checkpoints of #{Enum.join(cleared, ", ")}: each reads the stream " <>
        "from the start of the outbox the next time it starts"
    )
  end

  # The outbox lives in Server.Repo: nothing to adopt when it is not among
  # the repos migrated (the release tests point :ecto_repos at a repo of
  # their own).
  defp adopt_restored_rows do
    if Server.Repo in repos(), do: adopt_restored_rows(Server.Repo), else: :ok
  end

  defp adopt_restored_rows(repo) do
    {:ok, _moved, _started} =
      Ecto.Migrator.with_repo(repo, fn _repo -> DomainEvents.adopt_restored_rows() end)

    :ok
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
