defmodule Server.Repo.AddTookPlaceAtMigrationTest do
  # Migrates a throwaway database of its own through Server.ReleaseTestRepo,
  # whose configuration, like the release tests', lives in the application
  # environment the whole VM shares: not async.
  use ExUnit.Case, async: false

  alias Ecto.Adapters.Postgres
  alias Server.EventPlanning.Domain.EventStatus
  alias Server.ReleaseTestRepo

  @app :janus_server
  @migrations Application.app_dir(@app, "priv/repo/migrations")
  # The last migration before events kept the instant they took place.
  @before_took_place_at 20_261_212_015_635
  # The migration that adds it.
  @took_place_at 20_261_212_054_330

  @took_place_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
  @done_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"
  @scheduled_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5e"
  @settling_up_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5f"
  # 18:00 in Paris, 16:00 UTC, for 180 minutes: each event ends at 19:00 UTC.
  @starts_at "'2027-06-12 16:00:00Z'"
  # The statuses of an event that took place, which keeps the instant it
  # did, and those of one that did not, which has none.
  @took_place_statuses ["took_place", "settling_up", "done"]
  @not_took_place_statuses [
    "draft",
    "gauging_interest",
    "picking_a_date",
    "scheduled",
    "cancelled"
  ]
  @an_instant "'2027-06-12 19:00:01Z'"

  setup do
    repo_config =
      Server.Repo.config()
      |> Keyword.take([:username, :password, :hostname, :port])
      |> Keyword.put(:database, "#{Server.Repo.config()[:database]}_took_place_at_migration")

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

  # The archiving delay runs from the instant an event was marked as took
  # place: its EventTookPlace says when, while the outbox keeps it, and its
  # end, the earliest it could have been marked, stands in for it once
  # retention deleted it. A Done event keeps the instant too; an event
  # that did not take place gets none.
  test "gives each event that took place, or is done, the instant its EventTookPlace was recorded, or else its end" do
    marked_at = ~U[2027-06-12 19:00:42.123456Z]

    expected = [
      [@took_place_id, ~U[2027-06-12 19:00:42.123456Z]],
      [@done_id, ~U[2027-06-12 19:00:00.000000Z]],
      [@scheduled_id, nil],
      [@settling_up_id, ~U[2027-06-12 19:00:00.000000Z]]
    ]

    {:ok, took_place_at, _started} =
      Ecto.Migrator.with_repo(ReleaseTestRepo, fn repo ->
        _versions =
          Ecto.Migrator.run(repo, @migrations, :up, to: @before_took_place_at, log: false)

        insert_event!(repo, @took_place_id, "took_place")
        insert_event!(repo, @done_id, "done")
        insert_event!(repo, @scheduled_id, "scheduled")
        insert_event!(repo, @settling_up_id, "settling_up")
        record_took_place!(repo, @took_place_id, 1, marked_at)

        _versions = Ecto.Migrator.run(repo, @migrations, :up, all: true, log: false)

        repo.query!("SELECT id::text, took_place_at FROM event_planning.events ORDER BY id").rows
      end)

    assert took_place_at == expected
  end

  # An event marked more than once (a rolled back marking marked again)
  # has its archiving delay run from the first marking, the earliest it
  # could have been archived from.
  test "gives an event whose EventTookPlace was recorded twice the instant of the first" do
    first_marked_at = ~U[2027-06-12 19:00:42.123456Z]
    second_marked_at = ~U[2027-06-12 19:05:00.000000Z]
    expected = [[@took_place_id, ~U[2027-06-12 19:00:42.123456Z]]]

    {:ok, took_place_at, _started} =
      Ecto.Migrator.with_repo(ReleaseTestRepo, fn repo ->
        _versions =
          Ecto.Migrator.run(repo, @migrations, :up, to: @before_took_place_at, log: false)

        insert_event!(repo, @took_place_id, "took_place")
        record_took_place!(repo, @took_place_id, 1, second_marked_at)
        record_took_place!(repo, @took_place_id, 2, first_marked_at)
        _versions = Ecto.Migrator.run(repo, @migrations, :up, all: true, log: false)

        repo.query!("SELECT id::text, took_place_at FROM event_planning.events").rows
      end)

    assert took_place_at == expected
  end

  # The cases below must name every status, so that the check is pinned
  # for each.
  test "the statuses the check is pinned for are every status of the lifecycle" do
    expected = Enum.map(EventStatus.all(), &Atom.to_string/1)

    assert Enum.sort(@took_place_statuses ++ @not_took_place_statuses) == Enum.sort(expected)
  end

  # The archiving delay runs from the instant an event took place, so one
  # that took place, or any status past it, keeps it, and one before it, or
  # cancelled, has none, whatever writes the row.
  for {label, status, took_place_at} <-
        Enum.map(
          @took_place_statuses,
          &{"a #{&1} event with no instant it took place", &1, "NULL"}
        ) ++
          Enum.map(
            @not_took_place_statuses,
            &{"a #{&1} event with an instant it took place", &1, @an_instant}
          ) do
    test "the table refuses #{label}" do
      expected_constraint = "took_place_at_once_took_place"

      {:ok, error, _started} =
        Ecto.Migrator.with_repo(ReleaseTestRepo, fn repo ->
          _versions = Ecto.Migrator.run(repo, @migrations, :up, all: true, log: false)

          assert_raise Postgrex.Error, fn ->
            insert_event!(repo, @took_place_id, unquote(status), unquote(took_place_at))
          end
        end)

      assert error.postgres.constraint == expected_constraint
    end
  end

  for {label, status, took_place_at} <-
        Enum.map(
          @took_place_statuses,
          &{"a #{&1} event with the instant it took place", &1, @an_instant}
        ) ++
          Enum.map(
            @not_took_place_statuses,
            &{"a #{&1} event with no instant it took place", &1, "NULL"}
          ) do
    test "the table takes #{label}" do
      expected_inserted = 1

      {:ok, inserted, _started} =
        Ecto.Migrator.with_repo(ReleaseTestRepo, fn repo ->
          _versions = Ecto.Migrator.run(repo, @migrations, :up, all: true, log: false)
          insert_event!(repo, @took_place_id, unquote(status), unquote(took_place_at)).num_rows
        end)

      assert inserted == expected_inserted
    end
  end

  # An older server neither writes nor reads the instant: rolled back, the
  # table loses the column, its check and its index, and takes an event
  # marked Took place without it again.
  test "takes the instant an event took place, its check and its index away when rolled back" do
    expected = %{columns: [], constraints: [], indexes: [], inserted: 1}

    {:ok, rolled_back, _started} =
      Ecto.Migrator.with_repo(ReleaseTestRepo, fn repo ->
        _versions = Ecto.Migrator.run(repo, @migrations, :up, all: true, log: false)
        _versions = Ecto.Migrator.run(repo, @migrations, :down, to: @took_place_at, log: false)

        %{
          columns:
            repo.query!("""
            SELECT column_name FROM information_schema.columns
            WHERE table_schema = 'event_planning' AND column_name = 'took_place_at'
            """).rows,
          constraints:
            repo.query!(
              "SELECT conname FROM pg_constraint WHERE conname = 'took_place_at_once_took_place'"
            ).rows,
          indexes:
            repo.query!(
              "SELECT indexname FROM pg_indexes " <>
                "WHERE indexname = 'events_took_place_by_took_place_at_index'"
            ).rows,
          inserted: insert_event!(repo, @took_place_id, "took_place").num_rows
        }
      end)

    assert rolled_back == expected
  end

  defp record_took_place!(repo, event_id, event_version, occurred_at) do
    repo.query!(
      "INSERT INTO domain_events.outbox (type, payload, event_version, occurred_at) " <>
        "VALUES ('EventTookPlace', $1, $2, $3)",
      [%{"event_id" => event_id}, event_version, occurred_at]
    )
  end

  defp insert_event!(repo, event_id, status, took_place_at),
    do: insert_event_row!(repo, event_id, status, took_place_at: took_place_at)

  # Before the migration adds the took_place_at column, or once its
  # rollback dropped it: the row cannot name that column.
  defp insert_event!(repo, event_id, status), do: insert_event_row!(repo, event_id, status, [])

  # A draft has no forum channel yet, every other status has one. Each of
  # `columns` is a column and its SQL value, past those every row has.
  defp insert_event_row!(repo, event_id, status, columns) do
    forum_channel_id = if status == "draft", do: "NULL", else: "'1578694137836732426'"
    names = Enum.map_join(columns, fn {name, _value} -> ", #{name}" end)
    values = Enum.map_join(columns, fn {_name, value} -> ", #{value}" end)

    repo.query!("""
    INSERT INTO event_planning.events
      (id, discord_server_id, status, title, description, mode, starts_at, time_zone,
       duration_minutes, organizer_ids, forum_channel_id, version, inserted_at,
       updated_at#{names})
    VALUES
      ('#{event_id}', '1100000000000000001', '#{status}', 'Picnic by the lake', '',
       'fixed_date', #{@starts_at}, 'Europe/Paris', 180,
       ARRAY['0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b']::uuid[], #{forum_channel_id}, 1, now(),
       now()#{values})
    """)
  end
end
