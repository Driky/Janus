defmodule Server.ReleaseTest do
  # Each test points the :ecto_repos setting, which the whole VM shares, at
  # Server.ReleaseTestRepo.
  use ExUnit.Case, async: false

  alias Ecto.Adapters.Postgres
  alias Server.Release
  alias Server.ReleaseTestRepo

  @app :janus_server

  @moduletag :tmp_dir

  # Gives Server.ReleaseTestRepo a database of its own, named after this
  # checkout's test database so checkouts sharing one Postgres do not
  # collide, and the test's tmp dir as its priv folder. Ecto.Migrator looks
  # for migrations under the priv folder, which it joins onto the app's
  # directory, so the tmp dir is given relative to that directory.
  setup %{tmp_dir: tmp_dir} do
    repo_config =
      Server.Repo.config()
      |> Keyword.take([:username, :password, :hostname, :port])
      |> Keyword.merge(
        database: "#{Server.Repo.config()[:database]}_release",
        priv: Path.relative_to(tmp_dir, Application.app_dir(@app), force: true)
      )

    File.mkdir_p!(Path.join(tmp_dir, "migrations"))
    _ = Postgres.storage_down(repo_config)
    :ok = Postgres.storage_up(repo_config)

    previous_repos = Application.fetch_env!(@app, :ecto_repos)
    Application.put_env(@app, ReleaseTestRepo, repo_config)
    Application.put_env(@app, :ecto_repos, [ReleaseTestRepo])

    on_exit(fn ->
      Application.put_env(@app, :ecto_repos, previous_repos)
      Application.delete_env(@app, ReleaseTestRepo)
      :ok = Postgres.storage_down(repo_config)
    end)

    %{migrations: Path.join(tmp_dir, "migrations"), repo_config: repo_config}
  end

  test "migrate runs the pending migrations of each configured repo", %{migrations: migrations} do
    first_version = 20_260_101_000_000
    second_version = 20_260_102_000_000
    write_migration(migrations, first_version, "create_first", ~s[create table("first")])
    write_migration(migrations, second_version, "create_second", ~s[create table("second")])

    Release.migrate()

    assert migrated_versions() == [first_version, second_version]
  end

  # Coolify runs migrations as the pre-deploy command and aborts the deploy
  # only when it exits non-zero, which `bin/server eval` does when the
  # expression raises. Postgrex logs each refused connection, so the log is
  # captured to keep the output clean.
  @tag :capture_log
  test "migrate raises when the database cannot be reached", %{
    migrations: migrations,
    repo_config: repo_config
  } do
    # Nothing listens on port 1, so every connection attempt is refused. The
    # short queue settings make a checkout give up within milliseconds.
    closed_port = 1
    fast_give_up_ms = 10
    version = 20_260_101_000_000

    unreachable =
      Keyword.merge(repo_config,
        port: closed_port,
        queue_target: fast_give_up_ms,
        queue_interval: fast_give_up_ms
      )

    write_migration(migrations, version, "create_first", ~s[create table("first")])
    Application.put_env(@app, ReleaseTestRepo, unreachable)

    assert_raise DBConnection.ConnectionError, fn -> Release.migrate() end
  end

  test "migrate raises when a migration fails", %{migrations: migrations} do
    version = 20_260_101_000_000
    failing_change = ~s[execute "SELECT * FROM no_such_table"]
    write_migration(migrations, version, "select_missing_table", failing_change)

    assert_raise Postgrex.Error, fn -> Release.migrate() end
  end

  test "rollback reverts the migrations down to the given version", %{migrations: migrations} do
    first_version = 20_260_101_000_000
    second_version = 20_260_102_000_000
    write_migration(migrations, first_version, "create_first", ~s[create table("first")])
    write_migration(migrations, second_version, "create_second", ~s[create table("second")])
    Release.migrate()
    # The rollback compiles the migration files again, in the same VM here
    # (in production each `bin/server eval` starts a new one), which would
    # warn that their modules are redefined.
    previous_ignore_module_conflict = Code.get_compiler_option(:ignore_module_conflict)
    Code.put_compiler_option(:ignore_module_conflict, true)

    on_exit(fn ->
      Code.put_compiler_option(:ignore_module_conflict, previous_ignore_module_conflict)
    end)

    Release.rollback(ReleaseTestRepo, second_version)

    assert migrated_versions() == [first_version]
  end

  defp migrated_versions do
    {:ok, versions, _started} =
      Ecto.Migrator.with_repo(ReleaseTestRepo, &Ecto.Migrator.migrated_versions/1)

    Enum.sort(versions)
  end

  # Ecto.Migrator compiles each migration file into a module, so every file
  # gets a module name no other test uses: compiling one name twice warns.
  defp write_migration(migrations, version, name, change) do
    module = "Server.ReleaseTest.Migration#{System.unique_integer([:positive])}"

    File.write!(Path.join(migrations, "#{version}_#{name}.exs"), """
    defmodule #{module} do
      use Ecto.Migration

      def change do
        #{change}
      end
    end
    """)
  end
end
