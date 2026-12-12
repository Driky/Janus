defmodule Server.Repo.AddTookPlaceAtMigrationTest do
  # Migrates a throwaway database of its own through Server.ReleaseTestRepo,
  # whose configuration, like the release tests', lives in the application
  # environment the whole VM shares: not async.
  use ExUnit.Case, async: false

  alias Ecto.Adapters.Postgres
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
  # 18:00 in Paris, 16:00 UTC, for 180 minutes: each event ends at 19:00 UTC.
  @starts_at "'2027-06-12 16:00:00Z'"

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
    marked_at = "2027-06-12 19:00:42.123456+00"

    expected = [
      [@took_place_id, ~U[2027-06-12 19:00:42.123456Z]],
      [@done_id, ~U[2027-06-12 19:00:00.000000Z]],
      [@scheduled_id, nil]
    ]

    {:ok, took_place_at, _started} =
      Ecto.Migrator.with_repo(ReleaseTestRepo, fn repo ->
        _versions =
          Ecto.Migrator.run(repo, @migrations, :up, to: @before_took_place_at, log: false)

        insert_event!(repo, @took_place_id, "took_place")
        insert_event!(repo, @done_id, "done")
        insert_event!(repo, @scheduled_id, "scheduled")

        repo.query!(
          "INSERT INTO domain_events.outbox (type, payload, event_version, occurred_at) " <>
            "VALUES ('EventTookPlace', $1, 1, '#{marked_at}')",
          [%{"event_id" => @took_place_id}]
        )

        _versions = Ecto.Migrator.run(repo, @migrations, :up, all: true, log: false)

        repo.query!("SELECT id::text, took_place_at FROM event_planning.events ORDER BY id").rows
      end)

    assert took_place_at == expected
  end

  # The archiving job does what the consumer of the outbox that archived
  # at once did, so the records kept under its name go: its checkpoint no
  # longer holds back retention, and nobody is asked to replay or dismiss
  # what it parked. Any other consumer's stay.
  test "deletes the checkpoint, crash record and parked stream messages of the consumer that archived at once" do
    expected = %{
      consumer_positions: [["bot"]],
      stream_crashes: [["bot"]],
      parked_stream_messages: [["bot"]]
    }

    {:ok, consumers, _started} =
      Ecto.Migrator.with_repo(ReleaseTestRepo, fn repo ->
        _versions =
          Ecto.Migrator.run(repo, @migrations, :up, to: @before_took_place_at, log: false)

        for consumer <- ["bot", "server:archive_when_took_place"] do
          repo.query!(
            "INSERT INTO domain_events.consumer_positions " <>
              "(consumer, transaction_id, sequence, updated_at) VALUES ($1, '742', 18, now())",
            [consumer]
          )

          repo.query!(
            "INSERT INTO domain_events.stream_crashes (consumer, transaction_id, sequence, " <>
              "crashes, error, first_crashed_at, last_crashed_at) " <>
              "VALUES ($1, '742', 19, 1, '** (RuntimeError)', now(), now())",
            [consumer]
          )

          repo.query!(
            "INSERT INTO domain_events.parked_stream_messages (consumer, transaction_id, " <>
              "sequence, reason, error, crashes, parked_at, status, updated_at) " <>
              "VALUES ($1, '742', 17, 'crash', '** (RuntimeError)', 3, now(), 'open', now())",
            [consumer]
          )
        end

        _versions = Ecto.Migrator.run(repo, @migrations, :up, all: true, log: false)

        Map.new(
          [:consumer_positions, :stream_crashes, :parked_stream_messages],
          &{&1, repo.query!("SELECT consumer FROM domain_events.#{&1} ORDER BY consumer").rows}
        )
      end)

    assert consumers == expected
  end

  # The archiving delay runs from the instant an event took place, so one
  # that took place, or any status past it, keeps it, and one before it
  # has none, whatever writes the row.
  for {label, status, took_place_at} <- [
        {"an event that took place with no instant it did", "took_place", "NULL"},
        {"a done event with no instant it took place", "done", "NULL"},
        {"a scheduled event with an instant it took place", "scheduled", "'2027-06-12 19:00:01Z'"}
      ] do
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

  defp insert_event!(repo, event_id, status, took_place_at) do
    repo.query!("""
    INSERT INTO event_planning.events
      (id, discord_server_id, status, title, description, mode, starts_at, time_zone,
       duration_minutes, organizer_ids, forum_channel_id, version, took_place_at, inserted_at,
       updated_at)
    VALUES
      ('#{event_id}', '1100000000000000001', '#{status}', 'Picnic by the lake', '',
       'fixed_date', #{@starts_at}, 'Europe/Paris', 180,
       ARRAY['0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b']::uuid[], '1578694137836732426', 1,
       #{took_place_at}, now(), now())
    """)
  end

  defp insert_event!(repo, event_id, status) do
    repo.query!("""
    INSERT INTO event_planning.events
      (id, discord_server_id, status, title, description, mode, starts_at, time_zone,
       duration_minutes, organizer_ids, forum_channel_id, version, inserted_at, updated_at)
    VALUES
      ('#{event_id}', '1100000000000000001', '#{status}', 'Picnic by the lake', '',
       'fixed_date', #{@starts_at}, 'Europe/Paris', 180,
       ARRAY['0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b']::uuid[], '1578694137836732426', 1,
       now(), now())
    """)
  end
end
