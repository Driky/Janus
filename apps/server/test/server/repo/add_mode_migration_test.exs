defmodule Server.Repo.AddModeMigrationTest do
  # Migrates a throwaway database of its own through Server.ReleaseTestRepo,
  # whose configuration, like the release tests', lives in the application
  # environment the whole VM shares: not async.
  use ExUnit.Case, async: false

  alias Ecto.Adapters.Postgres
  alias Server.ReleaseTestRepo

  @app :janus_server
  @migrations Application.app_dir(@app, "priv/repo/migrations")
  # The last migration before events had a mode.
  @before_mode 20_261_210_140_049
  # The migration that adds the mode.
  @mode 20_261_211_090_000

  setup do
    repo_config =
      Server.Repo.config()
      |> Keyword.take([:username, :password, :hostname, :port])
      |> Keyword.put(:database, "#{Server.Repo.config()[:database]}_mode_migration")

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

  # Before the mode, the schedule stated it: an event or a request with
  # none was a call for interest, one with a schedule a fixed date.
  test "gives the events and draft requests already stored the mode their schedule states" do
    fixed_date_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
    call_for_interest_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"

    expected_modes = %{
      events: [[fixed_date_id, "fixed_date"], [call_for_interest_id, "call_for_interest"]],
      draft_requests: [[fixed_date_id, "fixed_date"], [call_for_interest_id, "call_for_interest"]]
    }

    {:ok, modes, _started} =
      Ecto.Migrator.with_repo(ReleaseTestRepo, fn repo ->
        _versions = Ecto.Migrator.run(repo, @migrations, :up, to: @before_mode, log: false)
        insert_drafted!(repo, fixed_date_id, "'2027-06-12 16:00:00Z', 'Europe/Paris', 180")
        insert_drafted!(repo, call_for_interest_id, "NULL, NULL, NULL")
        _versions = Ecto.Migrator.run(repo, @migrations, :up, all: true, log: false)

        %{
          events: modes!(repo, "SELECT id::text, mode FROM event_planning.events ORDER BY id"),
          draft_requests:
            modes!(
              repo,
              "SELECT event_id::text, mode FROM event_planning.draft_requests ORDER BY event_id"
            )
        }
      end)

    assert modes == expected_modes
  end

  # The stream sends an outbox row's payload as it was recorded, and its
  # EventDrafted now names the mode: a row recorded before the mode gets
  # the mode of the event it names, so every EventDrafted matches the spec.
  test "names in each EventDrafted already in the outbox the mode of the event it names" do
    fixed_date_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
    call_for_interest_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"

    expected_payloads = [
      %{"event_id" => fixed_date_id, "mode" => "fixed_date"},
      %{"event_id" => call_for_interest_id, "mode" => "call_for_interest"},
      %{"event_id" => fixed_date_id}
    ]

    {:ok, payloads, _started} =
      Ecto.Migrator.with_repo(ReleaseTestRepo, fn repo ->
        _versions = Ecto.Migrator.run(repo, @migrations, :up, to: @before_mode, log: false)
        insert_drafted!(repo, fixed_date_id, "'2027-06-12 16:00:00Z', 'Europe/Paris', 180")
        insert_drafted!(repo, call_for_interest_id, "NULL, NULL, NULL")
        insert_outbox_row!(repo, "EventDrafted", fixed_date_id)
        insert_outbox_row!(repo, "EventDrafted", call_for_interest_id)
        insert_outbox_row!(repo, "EventPublished", fixed_date_id)
        _versions = Ecto.Migrator.run(repo, @migrations, :up, all: true, log: false)

        repo.query!("SELECT payload FROM domain_events.outbox ORDER BY sequence").rows
        |> List.flatten()
      end)

    assert payloads == expected_payloads
  end

  # A mode is one of the two, and a fixed date has a schedule, in each
  # table: the rules hold for a row no command wrote too.
  for table <- ["events", "draft_requests"],
      {label, mode, schedule, constraint} <- [
        {"a mode it does not know", "poll", "NULL, NULL, NULL", "mode_is_known"},
        {"a fixed date with no schedule", "fixed_date", "NULL, NULL, NULL",
         "fixed_date_has_a_schedule"}
      ] do
    test "refuses in #{table} #{label}" do
      event_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
      expected_constraint = unquote(constraint)

      {:ok, error, _started} =
        Ecto.Migrator.with_repo(ReleaseTestRepo, fn repo ->
          _versions = Ecto.Migrator.run(repo, @migrations, :up, all: true, log: false)

          if unquote(table) == "draft_requests",
            do: insert_event!(repo, event_id, "'call_for_interest'", "NULL, NULL, NULL")

          insert = if unquote(table) == "events", do: &insert_event!/4, else: &insert_request!/4

          assert_raise Postgrex.Error, fn ->
            insert.(repo, event_id, "'#{unquote(mode)}'", unquote(schedule))
          end
        end)

      assert error.postgres.constraint == expected_constraint
    end
  end

  # Rolled back, the tables lose the column, and each EventDrafted in the
  # outbox its mode, as an older server records it.
  test "takes the mode out of the tables and of every EventDrafted in the outbox when rolled back" do
    event_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"

    expected = %{
      columns: [],
      payloads: [%{"event_id" => event_id}, %{"event_id" => event_id}]
    }

    {:ok, rolled_back, _started} =
      Ecto.Migrator.with_repo(ReleaseTestRepo, fn repo ->
        _versions = Ecto.Migrator.run(repo, @migrations, :up, all: true, log: false)

        insert_event!(
          repo,
          event_id,
          "'fixed_date'",
          "'2027-06-12 16:00:00Z', 'Europe/Paris', 180"
        )

        repo.query!(
          "INSERT INTO domain_events.outbox (type, payload, event_version) " <>
            "VALUES ($1, $2, 1), ($3, $4, 2)",
          [
            "EventDrafted",
            %{"event_id" => event_id, "mode" => "fixed_date"},
            "EventPublished",
            %{"event_id" => event_id}
          ]
        )

        _versions = Ecto.Migrator.run(repo, @migrations, :down, to: @mode, log: false)

        %{
          columns:
            repo.query!("""
            SELECT table_name FROM information_schema.columns
            WHERE table_schema = 'event_planning' AND column_name = 'mode'
            """).rows,
          payloads:
            repo.query!("SELECT payload FROM domain_events.outbox ORDER BY sequence").rows
            |> List.flatten()
        }
      end)

    assert rolled_back == expected
  end

  # An event with its mode and `schedule` as SQL values, once the mode
  # exists.
  defp insert_event!(repo, event_id, mode, schedule) do
    repo.query!("""
    INSERT INTO event_planning.events
      (id, discord_server_id, status, title, description, mode, starts_at, time_zone,
       duration_minutes, organizer_ids, inserted_at, updated_at)
    VALUES
      ('#{event_id}', '1100000000000000001', 'draft', 'Picnic by the lake', '', #{mode},
       #{schedule}, ARRAY['0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b']::uuid[], now(), now())
    """)
  end

  # A draft request with its mode and `schedule` as SQL values, once the
  # mode exists.
  defp insert_request!(repo, event_id, mode, schedule) do
    repo.query!("""
    INSERT INTO event_planning.draft_requests
      (acting_person_id, idempotency_key, event_id, discord_server_id, title, description,
       mode, starts_at, time_zone, duration_minutes, inserted_at)
    VALUES
      ('0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b', 'key-#{event_id}', '#{event_id}',
       '1100000000000000001', 'Picnic by the lake', '', #{mode}, #{schedule}, now())
    """)
  end

  # An event and the request that drafted it, with `schedule`, its start,
  # zone and duration as SQL values.
  defp insert_drafted!(repo, event_id, schedule) do
    repo.query!("""
    INSERT INTO event_planning.events
      (id, discord_server_id, status, title, description, starts_at, time_zone,
       duration_minutes, organizer_ids, inserted_at, updated_at)
    VALUES
      ('#{event_id}', '1100000000000000001', 'draft', 'Picnic by the lake', '', #{schedule},
       ARRAY['0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b']::uuid[], now(), now())
    """)

    repo.query!("""
    INSERT INTO event_planning.draft_requests
      (acting_person_id, idempotency_key, event_id, discord_server_id, title, description,
       starts_at, time_zone, duration_minutes, inserted_at)
    VALUES
      ('0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b', 'key-#{event_id}', '#{event_id}',
       '1100000000000000001', 'Picnic by the lake', '', #{schedule}, now())
    """)
  end

  defp insert_outbox_row!(repo, type, event_id) do
    repo.query!(
      "INSERT INTO domain_events.outbox (type, payload) VALUES ($1, $2)",
      [type, %{"event_id" => event_id}]
    )
  end

  defp modes!(repo, query), do: repo.query!(query).rows
end
