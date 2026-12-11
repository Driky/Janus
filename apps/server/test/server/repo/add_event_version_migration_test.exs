defmodule Server.Repo.AddEventVersionMigrationTest do
  # Migrates a throwaway database of its own through Server.ReleaseTestRepo,
  # whose configuration, like the release tests', lives in the application
  # environment the whole VM shares: not async.
  use ExUnit.Case, async: false

  alias Ecto.Adapters.Postgres
  alias Server.ReleaseTestRepo

  @app :janus_server
  @migrations Application.app_dir(@app, "priv/repo/migrations")
  # The last migration before Events had a version.
  @before_version 20_261_211_210_000
  # The migration that adds the Event version.
  @version 20_261_211_220_000

  setup do
    repo_config =
      Server.Repo.config()
      |> Keyword.take([:username, :password, :hostname, :port])
      |> Keyword.put(:database, "#{Server.Repo.config()[:database]}_event_version_migration")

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

  # Each Event's retained domain events take the versions 1..n in outbox
  # order, and the Event the highest, so the guard holds from the start.
  test "numbers the outbox rows of each Event in outbox order and gives the Event the highest" do
    picnic_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
    hike_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"
    quiet_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5e"

    expected = %{
      outbox: [
        ["EventDrafted", picnic_id, 1],
        ["EventDrafted", hike_id, 1],
        ["ForumChannelSet", nil, nil],
        ["EventPublished", picnic_id, 2],
        ["EventCancelled", picnic_id, 3]
      ],
      events: [[picnic_id, 3], [hike_id, 1], [quiet_id, 0]]
    }

    {:ok, migrated, _started} =
      Ecto.Migrator.with_repo(ReleaseTestRepo, fn repo ->
        _versions = Ecto.Migrator.run(repo, @migrations, :up, to: @before_version, log: false)
        Enum.each([picnic_id, hike_id, quiet_id], &insert_event!(repo, &1))
        insert_outbox_row!(repo, "EventDrafted", %{"event_id" => picnic_id})
        insert_outbox_row!(repo, "EventDrafted", %{"event_id" => hike_id})
        insert_outbox_row!(repo, "ForumChannelSet", %{"forum_channel_id" => "1234"})
        insert_outbox_row!(repo, "EventPublished", %{"event_id" => picnic_id})
        insert_outbox_row!(repo, "EventCancelled", %{"event_id" => picnic_id})
        _versions = Ecto.Migrator.run(repo, @migrations, :up, all: true, log: false)

        %{
          outbox:
            repo.query!("""
            SELECT type, payload->>'event_id', event_version FROM domain_events.outbox
            ORDER BY transaction_id, sequence
            """).rows,
          events:
            repo.query!("""
            SELECT id::text, version FROM event_planning.events
            ORDER BY version DESC, id
            """).rows
        }
      end)

    assert migrated == expected
  end

  # Every Event frozen before the cause existed was frozen by a critical
  # handler's failure, and a parked stream message takes the Event version
  # of its outbox row, as one parked since copies it.
  test "gives the frozen Events already stored the cause critical_failure and their held stream messages their row's Event version" do
    picnic_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
    expected = %{causes: [["critical_failure"]], parked_versions: [[2]]}

    {:ok, migrated, _started} =
      Ecto.Migrator.with_repo(ReleaseTestRepo, fn repo ->
        _versions = Ecto.Migrator.run(repo, @migrations, :up, to: @before_version, log: false)
        insert_event!(repo, picnic_id)
        insert_outbox_row!(repo, "EventDrafted", %{"event_id" => picnic_id})
        insert_outbox_row!(repo, "EventPublished", %{"event_id" => picnic_id})

        %{rows: [[frozen_id]]} =
          repo.query!("""
          INSERT INTO domain_events.frozen_events
            (consumer, event_id, status, frozen_at, updated_at)
          VALUES ('bot', '#{picnic_id}', 'frozen', now(), now())
          RETURNING id
          """)

        repo.query!(
          """
          INSERT INTO domain_events.parked_stream_messages
            (consumer, transaction_id, sequence, type, event_id, reason, frozen_event_id,
             error, parked_at, status, updated_at)
          SELECT 'bot', transaction_id, sequence, type, '#{picnic_id}', 'held', $1,
            'Bot.Notify failed', now(), 'open', now()
          FROM domain_events.outbox WHERE type = 'EventPublished'
          """,
          [frozen_id]
        )

        _versions = Ecto.Migrator.run(repo, @migrations, :up, all: true, log: false)

        %{
          causes: repo.query!("SELECT cause FROM domain_events.frozen_events").rows,
          parked_versions:
            repo.query!("SELECT event_version FROM domain_events.parked_stream_messages").rows
        }
      end)

    assert migrated == expected
  end

  # The bot rolls back first, then the server, whose rows an older server
  # reads as it always did: the versions and the cause are gone.
  test "takes the Event version and the cause of a freeze out of every table when rolled back" do
    expected_columns = []

    {:ok, columns, _started} =
      Ecto.Migrator.with_repo(ReleaseTestRepo, fn repo ->
        _versions = Ecto.Migrator.run(repo, @migrations, :up, all: true, log: false)
        _versions = Ecto.Migrator.run(repo, @migrations, :down, to: @version, log: false)

        repo.query!("""
        SELECT table_name, column_name FROM information_schema.columns
        WHERE (table_schema, table_name, column_name) IN (
          ('event_planning', 'events', 'version'),
          ('domain_events', 'outbox', 'event_version'),
          ('domain_events', 'outbox', 'payload_event_id'),
          ('domain_events', 'frozen_events', 'cause'),
          ('domain_events', 'parked_stream_messages', 'event_version')
        )
        """).rows
      end)

    assert columns == expected_columns
  end

  # The guard in the store itself: no row about an Event goes without its
  # version, whatever writes it.
  for {label, payload, event_version} <- [
        {"a row about an Event without its Event version",
         %{"event_id" => "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"}, nil},
        {"a row about no Event with an Event version", %{"forum_channel_id" => "1234"}, 1},
        {"a row whose Event version is below 1",
         %{"event_id" => "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"}, 0}
      ] do
    test "the outbox refuses #{label}" do
      payload = unquote(Macro.escape(payload))
      event_version = unquote(event_version)
      expected_constraint = "outbox_event_version_check"

      {:ok, error, _started} =
        Ecto.Migrator.with_repo(ReleaseTestRepo, fn repo ->
          _versions = Ecto.Migrator.run(repo, @migrations, :up, all: true, log: false)

          assert_raise Postgrex.Error, fn ->
            repo.query!(
              "INSERT INTO domain_events.outbox (type, payload, event_version) VALUES ($1, $2, $3)",
              ["RosterChanged", payload, event_version]
            )
          end
        end)

      assert error.postgres.constraint == expected_constraint
    end
  end

  test "the outbox refuses a second row of one Event with an Event version it holds already" do
    payload = %{"event_id" => "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"}
    event_version = 1
    expected_constraint = "outbox_event_version_index"

    {:ok, error, _started} =
      Ecto.Migrator.with_repo(ReleaseTestRepo, fn repo ->
        _versions = Ecto.Migrator.run(repo, @migrations, :up, all: true, log: false)

        insert =
          "INSERT INTO domain_events.outbox (type, payload, event_version) VALUES ($1, $2, $3)"

        repo.query!(insert, ["InterestDeclared", payload, event_version])

        assert_raise Postgrex.Error, fn ->
          repo.query!(insert, ["RosterChanged", payload, event_version])
        end
      end)

    assert error.postgres.constraint == expected_constraint
  end

  # During the forward deploy the older server still serves until the new
  # one is healthy: its freeze writes no cause, and must still be
  # recorded, as a critical failure, the only cause it knows.
  test "records a freeze that names no cause, as an older server writes it, as a critical failure" do
    event_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
    expected_causes = [["critical_failure"]]

    {:ok, causes, _started} =
      Ecto.Migrator.with_repo(ReleaseTestRepo, fn repo ->
        _versions = Ecto.Migrator.run(repo, @migrations, :up, all: true, log: false)

        repo.query!("""
        INSERT INTO domain_events.frozen_events
          (consumer, event_id, status, frozen_at, updated_at)
        VALUES ('bot', '#{event_id}', 'frozen', now(), now())
        """)

        repo.query!("SELECT cause FROM domain_events.frozen_events").rows
      end)

    assert causes == expected_causes
  end

  defp insert_event!(repo, event_id) do
    repo.query!("""
    INSERT INTO event_planning.events
      (id, discord_server_id, status, title, description, mode, starts_at, time_zone,
       duration_minutes, organizer_ids, inserted_at, updated_at)
    VALUES
      ('#{event_id}', '1100000000000000001', 'draft', 'Picnic by the lake', '', 'call_for_interest',
       NULL, NULL, NULL, ARRAY['0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b']::uuid[], now(), now())
    """)
  end

  # One statement per row, so each row is a transaction of its own, as
  # commands recorded them.
  defp insert_outbox_row!(repo, type, payload) do
    repo.query!("INSERT INTO domain_events.outbox (type, payload) VALUES ($1, $2)", [
      type,
      payload
    ])
  end
end
