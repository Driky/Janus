defmodule Server.Repo.AddTransactionIdMigrationTest do
  # Migrates a throwaway database of its own through Server.ReleaseTestRepo,
  # whose configuration, like the release tests', lives in the application
  # environment the whole VM shares: not async.
  use ExUnit.Case, async: false

  alias Ecto.Adapters.Postgres
  alias Server.ReleaseTestRepo

  @app :janus_server
  @migrations Application.app_dir(@app, "priv/repo/migrations")
  # The migration that created the outbox, before transaction IDs.
  @outbox_created 20_261_205_104_606

  setup do
    repo_config =
      Server.Repo.config()
      |> Keyword.take([:username, :password, :hostname, :port])
      |> Keyword.put(:database, "#{Server.Repo.config()[:database]}_outbox_migration")

    _ = Postgres.storage_down(repo_config)
    :ok = Postgres.storage_up(repo_config)
    Application.put_env(@app, ReleaseTestRepo, repo_config)

    # The migrator compiles the migration files again, which mix test has
    # already compiled to migrate the test database.
    previous_ignore_module_conflict = Code.get_compiler_option(:ignore_module_conflict)
    Code.put_compiler_option(:ignore_module_conflict, true)

    on_exit(fn ->
      Code.put_compiler_option(:ignore_module_conflict, previous_ignore_module_conflict)
      Application.delete_env(@app, ReleaseTestRepo)
      :ok = Postgres.storage_down(repo_config)
    end)
  end

  # The rows already in the outbox were committed under the old append
  # lock, in sequence order: they land in transaction 0, before every row
  # recorded afterwards, which records the ID of the transaction that
  # writes it.
  test "puts the rows already in the outbox in transaction 0, and each later row in its writer's transaction" do
    expected_existing_transaction_ids = [0, 0]

    {:ok, {existing_transaction_ids, [[later_transaction_id, writer_transaction_id]]}, _started} =
      Ecto.Migrator.with_repo(ReleaseTestRepo, fn repo ->
        _versions = Ecto.Migrator.run(repo, @migrations, :up, to: @outbox_created, log: false)
        insert_row!(repo)
        insert_row!(repo)
        _versions = Ecto.Migrator.run(repo, @migrations, :up, all: true, log: false)

        %{rows: existing} =
          repo.query!("SELECT transaction_id FROM domain_events.outbox ORDER BY sequence")

        %{rows: later} = insert_row!(repo, "RETURNING transaction_id, pg_current_xact_id()")
        {List.flatten(existing), later}
      end)

    assert existing_transaction_ids == expected_existing_transaction_ids
    assert later_transaction_id == writer_transaction_id
  end

  defp insert_row!(repo, returning \\ "") do
    repo.query!(
      "INSERT INTO domain_events.outbox (type, payload) VALUES ('RosterChanged', '{}') " <>
        returning
    )
  end
end
