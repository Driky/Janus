defmodule Server.Repo.AddCriticalFailureAtMigrationTest do
  # Migrates a throwaway database of its own through Server.ReleaseTestRepo,
  # whose configuration, like the release tests', lives in the application
  # environment the whole VM shares: not async.
  use ExUnit.Case, async: false

  alias Ecto.Adapters.Postgres
  alias Server.ReleaseTestRepo

  @app :janus_server
  @migrations Application.app_dir(@app, "priv/repo/migrations")
  # The last migration before a frozen record kept when its freeze became a
  # critical failure.
  @before_critical_failure_at 20_261_212_054_330
  # The migration that adds it.
  @critical_failure_at 20_261_212_070_821

  @critical_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
  @for_order_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"
  @resumed_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5e"

  setup do
    repo_config =
      Server.Repo.config()
      |> Keyword.take([:username, :password, :hostname, :port])
      |> Keyword.put(
        :database,
        "#{Server.Repo.config()[:database]}_critical_failure_at_migration"
      )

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

  # The alert's clock runs from the instant the freeze became a critical
  # failure. A record frozen for a critical failure, resumed ones
  # included, gets its frozen_at: the instant of its freeze, or, for one
  # frozen for order that turned since, the best instant known, which only
  # brings its alert earlier. One frozen for order gets none.
  test "gives each record frozen for a critical failure its frozen_at, and none to one frozen for order" do
    critical_frozen_at = ~U[2026-12-12 06:00:00.123456Z]
    for_order_frozen_at = ~U[2026-12-12 06:01:00.000000Z]
    resumed_frozen_at = ~U[2026-12-12 05:00:00.000000Z]

    expected = [
      [@critical_id, critical_frozen_at],
      [@for_order_id, nil],
      [@resumed_id, resumed_frozen_at]
    ]

    {:ok, critical_failure_at, _started} =
      Ecto.Migrator.with_repo(ReleaseTestRepo, fn repo ->
        _versions =
          Ecto.Migrator.run(repo, @migrations, :up, to: @before_critical_failure_at, log: false)

        insert_frozen!(repo, @critical_id, "frozen", "critical_failure", critical_frozen_at)
        insert_frozen!(repo, @for_order_id, "frozen", "out_of_order", for_order_frozen_at)
        insert_frozen!(repo, @resumed_id, "resumed", "critical_failure", resumed_frozen_at)

        _versions = Ecto.Migrator.run(repo, @migrations, :up, all: true, log: false)

        repo.query!(
          "SELECT event_id::text, critical_failure_at FROM domain_events.frozen_events " <>
            "ORDER BY event_id"
        ).rows
      end)

    assert critical_failure_at == expected
  end

  # A record frozen for order is out of the alert until a replay of it
  # fails, so it has no instant of critical failure, whatever writes the
  # row. (A record frozen for a critical failure always has one: what does
  # not give it gets it filled in, see the test below.)
  test "the table refuses a record frozen for order with an instant it became a critical failure" do
    expected_constraint = "critical_failure_at_once_critical_failure"
    frozen_at = ~U[2026-12-12 06:00:00.000000Z]

    {:ok, error, _started} =
      Ecto.Migrator.with_repo(ReleaseTestRepo, fn repo ->
        _versions = Ecto.Migrator.run(repo, @migrations, :up, all: true, log: false)

        assert_raise Postgrex.Error, fn ->
          repo.query!(
            "INSERT INTO domain_events.frozen_events " <>
              "(consumer, event_id, status, cause, frozen_at, critical_failure_at, updated_at) " <>
              "VALUES ('bot', $1, 'frozen', 'out_of_order', $2, $2, $2)",
            [Ecto.UUID.dump!(@for_order_id), frozen_at]
          )
        end
      end)

    assert error.postgres.constraint == expected_constraint
  end

  # During the forward deploy an older server still freezes Events, and
  # writes no instant: the freeze is still recorded, its clock started at
  # its frozen_at.
  test "fills the instant of a freeze an older server writes without one with its frozen_at" do
    frozen_at = ~U[2026-12-12 06:00:00.123456Z]
    expected = [[frozen_at]]

    {:ok, critical_failure_at, _started} =
      Ecto.Migrator.with_repo(ReleaseTestRepo, fn repo ->
        _versions = Ecto.Migrator.run(repo, @migrations, :up, all: true, log: false)
        insert_frozen!(repo, @critical_id, "frozen", "critical_failure", frozen_at)
        repo.query!("SELECT critical_failure_at FROM domain_events.frozen_events").rows
      end)

    assert critical_failure_at == expected
  end

  # An older server's failed replay turns a record frozen for order into
  # one frozen for a critical failure, writing no instant: the clock starts
  # at the transaction that turned it.
  test "fills the instant of a record frozen for order an older server turns with the instant it turned" do
    frozen_at = ~U[2026-12-12 06:00:00.000000Z]

    {:ok, [[critical_failure_at, turned_at]], _started} =
      Ecto.Migrator.with_repo(ReleaseTestRepo, fn repo ->
        _versions = Ecto.Migrator.run(repo, @migrations, :up, all: true, log: false)
        insert_frozen!(repo, @for_order_id, "frozen", "out_of_order", frozen_at)

        repo.query!(
          "UPDATE domain_events.frozen_events SET cause = 'critical_failure' " <>
            "RETURNING critical_failure_at, now()"
        ).rows
      end)

    assert critical_failure_at == turned_at
  end

  # Once set, the instant never moves: the trigger fills only an instant
  # never set, so a write that sets it to none keeps the one it had,
  # rather than start the clock again at that write.
  test "keeps the instant of a record when a write sets it to none" do
    frozen_at = ~U[2026-12-12 06:00:00.123456Z]
    expected = [[frozen_at]]

    {:ok, critical_failure_at, _started} =
      Ecto.Migrator.with_repo(ReleaseTestRepo, fn repo ->
        _versions = Ecto.Migrator.run(repo, @migrations, :up, all: true, log: false)
        insert_frozen!(repo, @critical_id, "frozen", "critical_failure", frozen_at)

        repo.query!(
          "UPDATE domain_events.frozen_events SET critical_failure_at = NULL " <>
            "RETURNING critical_failure_at"
        ).rows
      end)

    assert critical_failure_at == expected
  end

  # An older server neither writes nor reads the instant: rolled back, the
  # table loses the column, its check and the trigger that fills it.
  test "takes the instant, its check and its trigger away when rolled back" do
    expected = %{columns: [], constraints: [], triggers: [], functions: []}

    {:ok, rolled_back, _started} =
      Ecto.Migrator.with_repo(ReleaseTestRepo, fn repo ->
        _versions = Ecto.Migrator.run(repo, @migrations, :up, all: true, log: false)

        _versions =
          Ecto.Migrator.run(repo, @migrations, :down, to: @critical_failure_at, log: false)

        %{
          columns:
            repo.query!("""
            SELECT column_name FROM information_schema.columns
            WHERE table_schema = 'domain_events' AND column_name = 'critical_failure_at'
            """).rows,
          constraints:
            repo.query!(
              "SELECT conname FROM pg_constraint " <>
                "WHERE conname = 'critical_failure_at_once_critical_failure'"
            ).rows,
          triggers:
            repo.query!("SELECT tgname FROM pg_trigger WHERE tgname = 'fill_critical_failure_at'").rows,
          functions:
            repo.query!("SELECT proname FROM pg_proc WHERE proname = 'fill_critical_failure_at'").rows
        }
      end)

    assert rolled_back == expected
  end

  # A resumed record has the instant it resumed, as the table requires.
  defp insert_frozen!(repo, event_id, status, cause, frozen_at) do
    resumed_at = if status == "resumed", do: frozen_at

    repo.query!(
      "INSERT INTO domain_events.frozen_events " <>
        "(consumer, event_id, status, cause, frozen_at, resumed_at, updated_at) " <>
        "VALUES ('bot', $1, $2, $3, $4, $5, $4)",
      [Ecto.UUID.dump!(event_id), status, cause, frozen_at, resumed_at]
    )
  end
end
