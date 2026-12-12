defmodule Server.ReleaseTest do
  # Each test points the :ecto_repos setting, which the whole VM shares, at
  # Server.ReleaseTestRepo.
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO
  import ExUnit.CaptureLog

  alias Ecto.Adapters.Postgres
  alias Ecto.Adapters.SQL.Sandbox

  alias Server.DomainEvents.{
    ConsumerPositions,
    FrozenEvents,
    Outbox,
    ParkedStreamMessages,
    Position,
    VersionedDomainEvent
  }

  alias Server.DomainEventsFixture.WireEvent
  alias Server.Release
  alias Server.ReleaseTestRepo

  @app :janus_server
  @alert_after Application.compile_env!(:janus_server, [FrozenEvents, :alert_after])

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

  # The image's start command starts the server only when the migrations
  # exit zero, and `bin/server eval` exits non-zero when the expression
  # raises. Postgrex logs each refused connection, so the log is captured to
  # keep the output clean.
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

  # The image's start command runs migrate before every start, so this is
  # where a database restored into a new Postgres cluster gets its outbox
  # folded into transaction 0. The outbox lives in Server.Repo, the repo of
  # the SQL sandbox here, so this test migrates it inside a sandbox
  # transaction of its own, in which every migration has already run.
  test "migrate folds an outbox restored from another database into transaction 0" do
    owner = Sandbox.start_owner!(Server.Repo, shared: true)
    on_exit(fn -> Sandbox.stop_owner(owner) end)
    Application.put_env(@app, :ecto_repos, [Server.Repo])
    restored_transaction_id = 1_000_000_000_000
    expected_transaction_id = 0

    %{rows: [[sequence]]} =
      Server.Repo.query!(
        "INSERT INTO domain_events.outbox (transaction_id, type, payload) " <>
          "VALUES ($1::xid8, 'RosterChanged', '{}') RETURNING sequence",
        [restored_transaction_id]
      )

    {_versions, _log} = with_log(&Release.migrate/0)

    assert %{rows: [[^expected_transaction_id]]} =
             Server.Repo.query!(
               "SELECT transaction_id FROM domain_events.outbox WHERE sequence = $1",
               [sequence]
             )
  end

  # The Janus admin's step after a restore, or when rolling forward from a
  # rollback to a server that read the outbox by sequence: every consumer then
  # reads the stream from the start. The checkpoints live in Server.Repo, the
  # repo of the SQL sandbox here.
  test "reset_consumer_positions clears every consumer's checkpoint and returns the consumers it cleared" do
    owner = Sandbox.start_owner!(Server.Repo, shared: true)
    on_exit(fn -> Sandbox.stop_owner(owner) end)
    Application.put_env(@app, :ecto_repos, [Server.Repo])
    consumers = ["bot", "web"]
    position = %Position{transaction_id: 742, sequence: 18}
    for consumer <- consumers, do: :ok = ConsumerPositions.save(consumer, position)

    cleared = Release.reset_consumer_positions()

    assert {cleared, Enum.map(consumers, &ConsumerPositions.fetch/1)} ==
             {consumers, [:none, :none]}
  end

  # A consumer that is gone for good holds back retention at its
  # checkpoint: the Janus admin clears that one alone.
  test "reset_consumer_positions clears the named consumer's checkpoint only" do
    owner = Sandbox.start_owner!(Server.Repo, shared: true)
    on_exit(fn -> Sandbox.stop_owner(owner) end)
    Application.put_env(@app, :ecto_repos, [Server.Repo])
    position = %Position{transaction_id: 742, sequence: 18}
    :ok = ConsumerPositions.save("web", position)
    :ok = ConsumerPositions.save("bot", position)

    cleared = Release.reset_consumer_positions("web")

    assert {cleared, ConsumerPositions.fetch("bot"), ConsumerPositions.fetch("web")} ==
             {["web"], {:ok, position}, :none}
  end

  # An older server can write a retired consumer's checkpoint back during a
  # rolling deploy, and an old runbook or the retention warning can send the
  # Janus admin to clear it: no server of this release reads it from the
  # start afterwards.
  test "reset_consumer_positions says of a retired consumer it clears that no server reads it any more" do
    owner = Sandbox.start_owner!(Server.Repo, shared: true)
    on_exit(fn -> Sandbox.stop_owner(owner) end)
    Application.put_env(@app, :ecto_repos, [Server.Repo])
    previous_level = Logger.level()
    Logger.configure(level: :info)
    on_exit(fn -> Logger.configure(level: previous_level) end)
    retired_consumer = "server:archive_when_took_place"
    position = %Position{transaction_id: 742, sequence: 18}
    :ok = ConsumerPositions.save(retired_consumer, position)

    expected_line =
      "[info] cleared the stream checkpoint of server:archive_when_took_place, which is " <>
        "retired: no server reads it any more, and outbox retention deletes its records at " <>
        "each run anyway"

    log =
      capture_log([level: :info], fn ->
        Release.reset_consumer_positions(retired_consumer)
      end)

    assert log =~ expected_line
    refute log =~ "from the start"
  end

  # bin/server eval prints nothing of a return value: the Janus admin reads
  # what it prints.
  test "parked_stream_messages prints each open or replaying parked stream message of the consumer" do
    owner = Sandbox.start_owner!(Server.Repo, shared: true)
    on_exit(fn -> Sandbox.stop_owner(owner) end)
    Application.put_env(@app, :ecto_repos, [Server.Repo])
    consumer = "bot"
    gathering_id = Ecto.UUID.generate()
    error = "** (RuntimeError) the stream could not get past it\n    (bot) lib/stream.ex:1: f/1"
    open = record!(WireEvent.new("RosterChanged", %{"event_id" => gathering_id}))
    replaying = record!(WireEvent.new("EventPublished", %{}))
    {parked_open, _notices} = ParkedStreamMessages.park(consumer, Position.of(open), error, 3)
    _parked = ParkedStreamMessages.park(consumer, Position.of(replaying), error, 3)
    {:ok, asked} = ParkedStreamMessages.replay(consumer, Position.of(replaying), "ada")

    expected_output = """
    2 parked stream messages of consumer bot, open or replaying:
    - bot #{Position.to_string(Position.of(open))}: RosterChanged, envelope ID #{open.event_id}, \
    about Event #{gathering_id}; open, parked at #{DateTime.to_iso8601(parked_open.parked_at)} \
    after 3 crashes, 0 replays; error: ** (RuntimeError) the stream could not get past it
    - bot #{Position.to_string(Position.of(replaying))}: EventPublished, envelope ID \
    #{replaying.event_id}, about no Event; replaying, asked for by ada at \
    #{DateTime.to_iso8601(asked.replay_requested_at)}, not sent yet, parked at \
    #{DateTime.to_iso8601(asked.parked_at)} after 3 crashes, 1 replays; error: \
    ** (RuntimeError) the stream could not get past it
    """

    output = capture_io(fn -> Release.parked_stream_messages(consumer) end)

    assert output == expected_output
  end

  # A dismissed stream message crashes the stream again after a restore:
  # the Janus admin sees it was analyzed once, by whom and why.
  @tag :capture_log
  test "parked_stream_messages prints who dismissed a stream message parked again, and why" do
    owner = Sandbox.start_owner!(Server.Repo, shared: true)
    on_exit(fn -> Sandbox.stop_owner(owner) end)
    Application.put_env(@app, :ecto_repos, [Server.Repo])
    consumer = "bot"
    error = "** (RuntimeError) the stream could not get past it"
    reason = "the roster is right already"
    published = record!(WireEvent.new("EventPublished", %{}))
    position = Position.of(published)
    {_parked, _notices} = ParkedStreamMessages.park(consumer, position, error, 3)
    {:ok, _dismissed} = ParkedStreamMessages.dismiss(consumer, position, "ada", reason)
    {reparked, _notices} = ParkedStreamMessages.park(consumer, position, error, 3)

    expected_line =
      "- bot #{Position.to_string(position)}: EventPublished, envelope ID " <>
        "#{published.event_id}, about no Event; open (dismissed before by ada: #{reason}), " <>
        "parked at #{DateTime.to_iso8601(reparked.parked_at)} after 3 crashes, 0 replays; " <>
        "error: #{error}\n"

    output = capture_io(fn -> Release.parked_stream_messages(consumer) end)

    assert output =~ expected_line
  end

  test "replay_parked_stream_message asks for the replay and prints what happens next" do
    owner = Sandbox.start_owner!(Server.Repo, shared: true)
    on_exit(fn -> Sandbox.stop_owner(owner) end)
    Application.put_env(@app, :ecto_repos, [Server.Repo])
    consumer = "bot"
    position = Position.of(record!(WireEvent.roster_changed()))
    token = Position.to_string(position)
    _parked = ParkedStreamMessages.park(consumer, position, "** (RuntimeError) boom", 3)

    expected_output = """
    Asked for replay 1 of the parked stream message at position #{token} of consumer bot. \
    The consumer's stream sends it at its next poll, within seconds, and the consumer reports \
    how it went: list the parked stream messages to see it replayed, or open again.
    """

    {output, _log} =
      with_log(fn ->
        capture_io(fn -> Release.replay_parked_stream_message(consumer, token, "ada") end)
      end)

    assert {output, hd(ParkedStreamMessages.list(consumer: consumer)).status} ==
             {expected_output, "replaying"}
  end

  # The consumer may still be handling the replay sent before.
  test "replay_parked_stream_message prints that the replay sent before has no outcome yet" do
    owner = Sandbox.start_owner!(Server.Repo, shared: true)
    on_exit(fn -> Sandbox.stop_owner(owner) end)
    Application.put_env(@app, :ecto_repos, [Server.Repo])
    consumer = "bot"
    position = Position.of(record!(WireEvent.roster_changed()))
    token = Position.to_string(position)
    _parked = ParkedStreamMessages.park(consumer, position, "** (RuntimeError) boom", 3)

    {[sent], _log} =
      with_log(fn ->
        {:ok, _replaying} = ParkedStreamMessages.replay(consumer, position, "ada")
        [_claimed] = ParkedStreamMessages.claim_replays(consumer)
        ParkedStreamMessages.list(consumer: consumer)
      end)

    expected_line =
      "The previous request, replay 1, was sent at #{DateTime.to_iso8601(sent.replay_sent_at)} " <>
        "and has no outcome yet: the consumer may still be handling it, so it may handle the " <>
        "stream message at position #{token} twice.\n"

    {output, _log} =
      with_log(fn ->
        capture_io(fn -> Release.replay_parked_stream_message(consumer, token, "ada") end)
      end)

    assert output =~ expected_line
  end

  test "replay_parked_stream_message prints why it refused a replay" do
    owner = Sandbox.start_owner!(Server.Repo, shared: true)
    on_exit(fn -> Sandbox.stop_owner(owner) end)
    Application.put_env(@app, :ecto_repos, [Server.Repo])
    expected_output = "Refused: no stream message of that consumer is parked there.\n"

    {output, _log} =
      with_log(fn ->
        capture_io(fn -> Release.replay_parked_stream_message("bot", "742-18", "ada") end)
      end)

    assert output == expected_output
  end

  # A server older than the retirement may park a stream message of the
  # retired consumer during a rolling deploy; no stream sends its replay.
  test "replay_parked_stream_message refuses a stream message of a retired consumer, which nothing consumes any more" do
    owner = Sandbox.start_owner!(Server.Repo, shared: true)
    on_exit(fn -> Sandbox.stop_owner(owner) end)
    Application.put_env(@app, :ecto_repos, [Server.Repo])
    retired_consumer = "server:archive_when_took_place"
    position = Position.of(record!(WireEvent.roster_changed()))
    token = Position.to_string(position)
    _parked = ParkedStreamMessages.park(retired_consumer, position, "** (RuntimeError) boom", 3)

    expected_output =
      "Refused: consumer server:archive_when_took_place is retired, nothing consumes its " <>
        "stream messages any more; outbox retention deletes its records at its next run.\n"

    {output, _log} =
      with_log(fn ->
        capture_io(fn -> Release.replay_parked_stream_message(retired_consumer, token, "ada") end)
      end)

    assert {output, hd(ParkedStreamMessages.list(consumer: retired_consumer)).status} ==
             {expected_output, "open"}
  end

  # The Janus admin copies the token from a listing or a log line.
  test "replay_parked_stream_message prints how to write a position it cannot read" do
    expected_output =
      ~s|Refused: "latest" is not a position: give it as a listing or a log line writes it, | <>
        "<transaction>-<sequence>, such as 742-18.\n"

    output =
      capture_io(fn -> Release.replay_parked_stream_message("bot", "latest", "ada") end)

    assert output == expected_output
  end

  test "dismiss_parked_stream_message dismisses it, recording who and why, and prints so" do
    owner = Sandbox.start_owner!(Server.Repo, shared: true)
    on_exit(fn -> Sandbox.stop_owner(owner) end)
    Application.put_env(@app, :ecto_repos, [Server.Repo])
    consumer = "bot"
    position = Position.of(record!(WireEvent.roster_changed()))
    token = Position.to_string(position)
    reason = "the decode bug is fixed, and the roster is right already"
    _parked = ParkedStreamMessages.park(consumer, position, "** (RuntimeError) boom", 3)

    expected_output = """
    Dismissed the parked stream message at position #{token} of consumer bot: the consumer \
    never gets it again, and its record stays, closed, for the audit trail.
    """

    {output, _log} =
      with_log(fn ->
        capture_io(fn ->
          Release.dismiss_parked_stream_message(consumer, token, "ada", reason)
        end)
      end)

    [record] = ParkedStreamMessages.list(consumer: consumer, include_closed: true)

    assert {output, record.status, record.dismissed_by, record.dismissal_reason} ==
             {expected_output, "dismissed", "ada", reason}
  end

  # Dismissing says the consumer never gets the stream message again, of a
  # consumer that gets nothing any more; retention deletes the record.
  test "dismiss_parked_stream_message refuses a stream message of a retired consumer, which nothing consumes any more" do
    owner = Sandbox.start_owner!(Server.Repo, shared: true)
    on_exit(fn -> Sandbox.stop_owner(owner) end)
    Application.put_env(@app, :ecto_repos, [Server.Repo])
    retired_consumer = "server:archive_when_took_place"
    position = Position.of(record!(WireEvent.roster_changed()))
    token = Position.to_string(position)
    _parked = ParkedStreamMessages.park(retired_consumer, position, "** (RuntimeError) boom", 3)

    expected_output =
      "Refused: consumer server:archive_when_took_place is retired, nothing consumes its " <>
        "stream messages any more; outbox retention deletes its records at its next run.\n"

    {output, _log} =
      with_log(fn ->
        capture_io(fn ->
          Release.dismiss_parked_stream_message(retired_consumer, token, "ada", "gone")
        end)
      end)

    assert {output, hd(ParkedStreamMessages.list(consumer: retired_consumer)).status} ==
             {expected_output, "open"}
  end

  test "parked_stream_messages prints those of every consumer, each line naming its consumer" do
    owner = Sandbox.start_owner!(Server.Repo, shared: true)
    on_exit(fn -> Sandbox.stop_owner(owner) end)
    Application.put_env(@app, :ecto_repos, [Server.Repo])
    bots = Position.of(record!(WireEvent.roster_changed()))
    webs = Position.of(record!(WireEvent.roster_changed()))
    _parked = ParkedStreamMessages.park("bot", bots, "** (RuntimeError) boom", 3)
    _parked = ParkedStreamMessages.park("web", webs, "** (RuntimeError) boom", 3)
    expected_header = "2 parked stream messages of every consumer, open or replaying:"

    output = capture_io(fn -> Release.parked_stream_messages() end)

    assert [^expected_header, "- bot " <> _bots_line, "- web " <> _webs_line] =
             String.split(output, "\n", trim: true)
  end

  # What a Janus admin needs to decide: why it is frozen, what failed,
  # since when, how often it was retried, since when it is a critical
  # failure and when they are alerted, or whether they were.
  @tag :capture_log
  test "frozen_events prints each frozen Event of the consumer, with its cause, its head, how many stream messages it holds back, its retries and when the Janus admin is alerted" do
    owner = Sandbox.start_owner!(Server.Repo, shared: true)
    on_exit(fn -> Sandbox.stop_owner(owner) end)
    Application.put_env(@app, :ecto_repos, [Server.Repo])
    consumer = "bot"
    gathering_id = Ecto.UUID.generate()
    error = "The domain event handler Bot.Notify failed on RosterChanged: it returned :error"
    head = record!(WireEvent.new("RosterChanged", %{"event_id" => gathering_id}))
    behind = record!(WireEvent.new("RosterChanged", %{"event_id" => gathering_id}))
    {:ok, frozen} = FrozenEvents.freeze(consumer, Position.of(head), gathering_id, error)
    {:ok, :held} = FrozenEvents.hold(consumer, Position.of(behind), gathering_id)
    alert_due_at = DateTime.add(frozen.critical_failure_at, @alert_after, :millisecond)

    expected_output = """
    1 frozen Events of consumer bot:
    - bot Event #{gathering_id}: frozen since #{DateTime.to_iso8601(frozen.frozen_at)}, \
    cause critical_failure, holds back 2 stream messages; head \
    #{Position.to_string(Position.of(head))}: RosterChanged, Event version 1, envelope ID \
    #{head.event_id}, open; 0 retries, next retry at \
    #{DateTime.to_iso8601(frozen.next_retry_at)}; critical failure since \
    #{DateTime.to_iso8601(frozen.critical_failure_at)}, alert due at \
    #{DateTime.to_iso8601(alert_due_at)}; error: #{error}
    """

    output = capture_io(fn -> Release.frozen_events(consumer) end)

    assert output == expected_output
  end

  # Once the retry job alerted the Janus admin, the listing says when.
  @tag :capture_log
  test "frozen_events prints when the Janus admin was alerted of a frozen Event" do
    owner = Sandbox.start_owner!(Server.Repo, shared: true)
    on_exit(fn -> Sandbox.stop_owner(owner) end)
    Application.put_env(@app, :ecto_repos, [Server.Repo])
    consumer = "bot"
    gathering_id = Ecto.UUID.generate()
    error = "The domain event handler Bot.Notify failed on RosterChanged: it returned :error"
    head = record!(WireEvent.new("RosterChanged", %{"event_id" => gathering_id}))
    {:ok, frozen} = FrozenEvents.freeze(consumer, Position.of(head), gathering_id, error)
    alert_at = DateTime.add(frozen.critical_failure_at, @alert_after, :millisecond)
    _requested = FrozenEvents.retry_due(alert_at)

    expected_text =
      "; critical failure since #{DateTime.to_iso8601(frozen.critical_failure_at)}, " <>
        "alerted at #{DateTime.to_iso8601(alert_at)}; "

    output = capture_io(fn -> Release.frozen_events(consumer) end)

    assert output =~ expected_text
  end

  # An Event frozen for order is out of the alert until a replay of it
  # fails: the listing says it has no critical failure.
  @tag :capture_log
  test "frozen_events prints that an Event frozen for order has no critical failure, so no alert" do
    owner = Sandbox.start_owner!(Server.Repo, shared: true)
    on_exit(fn -> Sandbox.stop_owner(owner) end)
    Application.put_env(@app, :ecto_repos, [Server.Repo])
    consumer = "bot"
    gathering_id = Ecto.UUID.generate()
    early = record_version!(gathering_id, 2)
    _awaited = record_version!(gathering_id, 1)
    {:ok, :held} = FrozenEvents.hold(consumer, Position.of(early), gathering_id)
    expected_text = "; no critical failure, so no alert; "

    output = capture_io(fn -> Release.frozen_events(consumer) end)

    assert output =~ expected_text
  end

  # A held stream message crashed nothing: the listing says why it is parked, and
  # behind which frozen Event.
  @tag :capture_log
  test "parked_stream_messages prints a held stream message as held back while its Event is frozen" do
    owner = Sandbox.start_owner!(Server.Repo, shared: true)
    on_exit(fn -> Sandbox.stop_owner(owner) end)
    Application.put_env(@app, :ecto_repos, [Server.Repo])
    consumer = "bot"
    gathering_id = Ecto.UUID.generate()
    error = "The domain event handler Bot.Notify failed on RosterChanged: it returned :error"
    head = record!(WireEvent.new("RosterChanged", %{"event_id" => gathering_id}))
    behind = record!(WireEvent.new("RosterChanged", %{"event_id" => gathering_id}))
    {:ok, _frozen} = FrozenEvents.freeze(consumer, Position.of(head), gathering_id, error)
    {:ok, :held} = FrozenEvents.hold(consumer, Position.of(behind), gathering_id)
    [_head, held] = ParkedStreamMessages.list(consumer: consumer)

    expected_line =
      "- bot #{Position.to_string(Position.of(behind))}: RosterChanged, envelope ID " <>
        "#{behind.event_id}, about Event #{gathering_id}; open, held back at " <>
        "#{DateTime.to_iso8601(held.parked_at)} while Event #{gathering_id} is frozen for " <>
        "bot, 0 replays; error: none\n"

    output = capture_io(fn -> Release.parked_stream_messages(consumer) end)

    assert output =~ expected_line
  end

  defp record!(event) do
    {:ok, [published]} =
      Server.Repo.transact(fn ->
        {:ok, Outbox.append(Server.DomainEventsFixture.versioned([event]))}
      end)

    published
  end

  # Records one RosterChanged about the Event `gathering_id` with the Event
  # version `event_version`, whatever versions the outbox holds.
  defp record_version!(gathering_id, event_version) do
    event =
      VersionedDomainEvent.new(
        WireEvent.new("RosterChanged", %{"event_id" => gathering_id}),
        event_version
      )

    {:ok, [published]} = Server.Repo.transact(fn -> {:ok, Outbox.append([event])} end)
    published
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
