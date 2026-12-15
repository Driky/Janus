defmodule Server.Repo.CloseDatePollsLeftOpenMigrationTest do
  # Migrates a throwaway database of its own through Server.ReleaseTestRepo,
  # whose configuration, like the release tests', lives in the application
  # environment the whole VM shares: not async.
  use ExUnit.Case, async: false

  alias Ecto.Adapters.Postgres
  alias Server.ReleaseTestRepo

  @app :janus_server
  @migrations Application.app_dir(@app, "priv/repo/migrations")
  # The last migration before a set date and a cancel closed the poll.
  @before_backfill 20_261_215_073_002

  @event_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
  @event_version 5
  @poll_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a01"
  @interested_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5a"
  @going_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @withdrawn_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"
  @no_participation_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5e"

  setup do
    repo_config =
      Server.Repo.config()
      |> Keyword.take([:username, :password, :hostname, :port])
      |> Keyword.put(:database, "#{Server.Repo.config()[:database]}_polls_left_open_migration")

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

  # What ended the vote first is why the poll closed: an event whose date
  # was set keeps that it was, cancelled since or not.
  for {label, status, date_set?, reason} <- [
        {"scheduled by a set date", "scheduled", true, "set_date"},
        {"that took place since its date was set", "took_place", true, "set_date"},
        {"cancelled while it picked a date", "cancelled", false, "cancel"},
        {"cancelled after its date was set", "cancelled", true, "set_date"}
      ] do
    test "closes the poll left open on an event #{label}, reason #{reason}, recording nothing" do
      event = %{status: unquote(status), date_set?: unquote(date_set?)}
      expected = %{poll: ["closed", unquote(reason)], event_version: @event_version, outbox: 0}

      assert migrated(event, {"open", nil}) == expected
    end
  end

  for {label, event_status, poll_status, closed_reason} <- [
        {"the open poll of an event still picking a date", "picking_a_date", "open", nil},
        {"a poll closed at its deadline on an event scheduled since", "scheduled", "closed",
         "deadline"}
      ] do
    test "leaves #{label} as it is" do
      event = %{status: unquote(event_status), date_set?: unquote(event_status) == "scheduled"}
      poll = {unquote(poll_status), unquote(closed_reason)}

      assert migrated(event, poll).poll == Tuple.to_list(poll)
    end
  end

  # The roster as the set date or the cancel left it is not stored: as it
  # is now is the nearest known.
  test "freezes which ballots the tally counts to those of the roster as it is now" do
    expected = [
      [@interested_id, true],
      [@going_id, true],
      [@withdrawn_id, false],
      [@no_participation_id, false]
    ]

    counted =
      migrate(
        fn repo ->
          insert_event!(repo, %{status: "scheduled", date_set?: true})
          insert_poll!(repo, {"open", nil})
          insert_participation!(repo, @interested_id, "interested")
          insert_participation!(repo, @going_id, "going")
          insert_participation!(repo, @withdrawn_id, "withdrawn")
          Enum.each(expected, fn [person_id, _counted] -> insert_ballot!(repo, person_id) end)
        end,
        fn repo ->
          repo.query!(
            "SELECT person_id::text, counted FROM event_planning.date_poll_ballots ORDER BY person_id"
          ).rows
        end
      )

    assert counted == expected
  end

  # The poll, the Event version and the count of outbox rows once `event`
  # and its poll, as an older server left them, were migrated.
  defp migrated(event, poll) do
    migrate(
      fn repo ->
        insert_event!(repo, event)
        insert_poll!(repo, poll)
      end,
      fn repo ->
        [poll] = repo.query!("SELECT status, closed_reason FROM event_planning.date_polls").rows
        [[version]] = repo.query!("SELECT version FROM event_planning.events").rows
        [[outbox]] = repo.query!("SELECT count(*) FROM domain_events.outbox").rows
        %{poll: poll, event_version: version, outbox: outbox}
      end
    )
  end

  defp migrate(store, read) do
    {:ok, result, _started} =
      Ecto.Migrator.with_repo(ReleaseTestRepo, fn repo ->
        _versions = Ecto.Migrator.run(repo, @migrations, :up, to: @before_backfill, log: false)
        store.(repo)
        _versions = Ecto.Migrator.run(repo, @migrations, :up, all: true, log: false)
        read.(repo)
      end)

    result
  end

  # An event that picks a date has no schedule; every other one has the
  # date set, or, cancelled while it picked a date, none.
  defp insert_event!(repo, %{status: status, date_set?: date_set?}) do
    schedule =
      if date_set?,
        do: "'2027-06-12 16:00:00Z', 'Europe/Paris', 180",
        else: "NULL, NULL, NULL"

    took_place_at = if status == "took_place", do: "'2027-06-12 19:00:01Z'", else: "NULL"

    repo.query!("""
    INSERT INTO event_planning.events
      (id, discord_server_id, status, title, description, mode, starts_at, time_zone,
       duration_minutes, organizer_ids, forum_channel_id, version, date_set, took_place_at,
       inserted_at, updated_at)
    VALUES
      ('#{@event_id}', '1100000000000000001', '#{status}', 'Picnic by the lake', '',
       'call_for_interest', #{schedule}, ARRAY['#{@going_id}']::uuid[],
       '1578694137836732426', #{@event_version}, #{date_set?}, #{took_place_at}, now(), now())
    """)
  end

  defp insert_poll!(repo, {status, closed_reason}) do
    repo.query!(
      """
      INSERT INTO event_planning.date_polls
        (id, event_id, status, closed_reason, opened_at, deadline_at, duration_minutes,
         time_zone, bump_every_day, inserted_at, updated_at)
      VALUES
        ('#{@poll_id}', '#{@event_id}', $1, $2, '2026-12-06 12:00:00Z',
         '2027-06-09 16:00:00Z', 180, 'Europe/Paris', false, now(), now())
      """,
      [status, closed_reason]
    )
  end

  defp insert_ballot!(repo, person_id) do
    repo.query!("""
    INSERT INTO event_planning.date_poll_ballots
      (date_poll_id, person_id, first_cast_at, inserted_at, updated_at)
    VALUES ('#{@poll_id}', '#{person_id}', now(), now(), now())
    """)
  end

  defp insert_participation!(repo, person_id, status) do
    joined_at = if status in ["interested", "going"], do: "now()", else: "NULL"

    repo.query!("""
    INSERT INTO event_planning.participations
      (event_id, person_id, status, joined_at, inserted_at, updated_at)
    VALUES ('#{@event_id}', '#{person_id}', '#{status}', #{joined_at}, now(), now())
    """)
  end
end
