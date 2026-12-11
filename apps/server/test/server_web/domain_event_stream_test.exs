defmodule ServerWeb.DomainEventStreamTest do
  # Not async: some tests assert on the whole captured log, which would
  # catch other tests' lines, and one renames the outbox, which locks it
  # until that test ends.
  use Server.DataCase, async: false

  import ExUnit.CaptureLog
  import OpenApiSpex.TestAssertions

  alias Server.DomainEvents

  alias Server.DomainEvents.{
    Announcer,
    FrozenEvents,
    Outbox,
    ParkedStreamMessages,
    Position,
    VersionedDomainEvent
  }

  alias Server.DomainEventsFixture.WireEvent
  alias ServerWeb.{ChunkSpy, DomainEventStream, Sse, StreamPosition}

  @path "/api/domain-events"
  # Long enough that a test never sees a poll or a keep-alive it did not ask for.
  @quiet 60_000
  @receive_wait 2_000

  setup %{test: test} do
    %{pubsub: start_pubsub(test), tasks: start_supervised!(Task.Supervisor)}
  end

  # The envelope names the Event its domain event is about, and its Event
  # version, beside its type, so a consumer can hold back the stream
  # messages of one Event and tell their order.
  test "sends each domain event past the given position as a stream message with its position as id and its envelope, naming its Event and Event version, as data",
       %{pubsub: pubsub, tasks: tasks} do
    events = [WireEvent.roster_changed(), WireEvent.roster_changed()]
    spec = ServerWeb.ApiSpec.spec()

    {:ok, _result, [first, second]} = record(events, pubsub)

    expected =
      for {published, event} <- [{first, hd(events)}, {second, List.last(events)}] do
        %{
          "id" => id_of(published),
          "data" => %{
            "type" => event.type,
            "id" => published.event_id,
            "event_id" => event.payload["event_id"],
            "event_version" => published.event_version,
            "occurred_at" => DateTime.to_iso8601(published.occurred_at),
            "data" => event.payload
          }
        }
      end

    _stream = start_stream(tasks, just_before(first), pubsub: pubsub)

    [first_message, second_message] = messages = receive_events(2)

    assert messages == expected
    assert_schema(first_message["data"], "DomainEvent", spec)
    assert_schema(second_message["data"], "DomainEvent", spec)
  end

  # Coolify's Traefik and any proxy in between must pass each message on at
  # once: no caching, no buffering, no compression (which holds bytes back
  # until a block fills).
  test "answers 200 with the text/event-stream content type and headers that keep proxies from holding it back",
       %{pubsub: pubsub, tasks: tasks} do
    expected_status = 200

    expected_headers = [
      {"content-type", "text/event-stream"},
      {"cache-control", "no-cache, no-transform"},
      {"x-accel-buffering", "no"}
    ]

    _stream = start_stream(tasks, Position.start(), pubsub: pubsub)

    assert_receive {:chunk_spy, :headers, ^expected_status, headers}, @receive_wait
    assert expected_headers -- headers == []
  end

  # A generic SSE client waits this long before it reconnects, instead of
  # its own default.
  test "starts with the retry field, before any stream message", %{pubsub: pubsub, tasks: tasks} do
    retry = 3_000
    expected_retry = "3000"
    {:ok, _result, [published]} = record([WireEvent.roster_changed()], pubsub)

    _stream = start_stream(tasks, just_before(published), pubsub: pubsub, retry: retry)

    assert [%{"retry" => ^expected_retry}, %{"id" => _id}] =
             receive_messages(2, fn _message -> true end)
  end

  # A context can record a domain event before the API spec describes it; a
  # client could not decode it, and the stream must not stall on it.
  test "skips a domain event whose type has no DomainEvent variant, logging its type and position but not its payload",
       %{pubsub: pubsub, tasks: tasks} do
    unknown_type = "GuestTeleported"
    secret = "the guest's home address"
    unknown = WireEvent.new(unknown_type, %{"destination" => secret})
    known = WireEvent.roster_changed()

    {:ok, _result, [skipped, sent]} = record([unknown, known], pubsub)
    expected_id = id_of(sent)

    {[message], log} =
      with_log(fn ->
        _stream = start_stream(tasks, just_before(skipped), pubsub: pubsub)
        receive_events(1)
      end)

    assert %{"id" => ^expected_id} = message

    assert log =~
             "skipped domain event #{skipped.event_id} at position #{id_of(skipped)}: " <>
               "its type #{unknown_type} has no DomainEvent variant"

    refute log =~ secret
  end

  # Without it, the client's Last-Event-ID stays behind the skipped domain
  # events, and each reconnect reads them and warns about them again. A stream
  # message with an id and no data moves the client's Last-Event-ID and
  # dispatches nothing.
  test "sends an id with no data after domain events it skipped, so the client resumes past them",
       %{pubsub: pubsub, tasks: tasks} do
    unknown = WireEvent.new("GuestTeleported", %{"destination" => "the moon"})

    {:ok, _result, [sent, skipped]} =
      record([WireEvent.roster_changed(), unknown], pubsub)

    expected_sent_id = id_of(sent)
    expected_id_only = %{"id" => id_of(skipped)}

    {messages, _log} =
      with_log(fn ->
        _stream = start_stream(tasks, just_before(sent), pubsub: pubsub)
        receive_messages(2, &Map.has_key?(&1, "id"))
      end)

    assert [%{"id" => ^expected_sent_id, "data" => _data}, ^expected_id_only] = messages
  end

  # A client that resumes past the outbox's last row hears nothing until
  # the outbox passes its position. The stream still serves it (the outbox
  # catches up), but the log must say why it is quiet.
  test "still serves a client that resumes past the outbox's last position, warning with both positions",
       %{pubsub: pubsub, tasks: tasks} do
    ahead_by = 1_000
    {:ok, _result, [latest]} = record([WireEvent.roster_changed()], pubsub)

    resume_after = %Position{
      transaction_id: latest.transaction_id,
      sequence: latest.sequence + ahead_by
    }

    {[retry_message], log} =
      with_log(fn ->
        _stream = start_stream(tasks, resume_after, pubsub: pubsub)
        receive_messages(1, &Map.has_key?(&1, "retry"))
      end)

    assert %{"retry" => _retry} = retry_message

    assert log =~
             "domain event stream resumes after position #{StreamPosition.event_id(resume_after)}, " <>
               "past the outbox's last position #{id_of(latest)}"
  end

  # A backlog is read a batch at a time, so it is never loaded whole.
  test "sends a backlog larger than one batch, every domain event in reading order",
       %{pubsub: pubsub, tasks: tasks} do
    batch_size = 2
    events = for _event <- 1..5, do: WireEvent.roster_changed()

    {:ok, _result, published} = record(events, pubsub)
    expected_ids = Enum.map(published, &id_of/1)

    _stream =
      start_stream(tasks, just_before(hd(published)), pubsub: pubsub, batch_size: batch_size)

    assert Enum.map(receive_events(length(events)), & &1["id"]) == expected_ids
  end

  test "sends a domain event committed while the stream is open, once the command wakes it",
       %{pubsub: pubsub, tasks: tasks} do
    {:ok, _result, [before]} = record([WireEvent.roster_changed()], pubsub)
    _stream = start_stream(tasks, just_before(before), pubsub: pubsub)
    [_before_message] = receive_events(1)

    {:ok, _result, [later]} = record([WireEvent.roster_changed()], pubsub)
    expected_id = id_of(later)

    assert [%{"id" => ^expected_id}] = receive_events(1)
  end

  # A wake-up is best effort: the PubSub may be restarting when a command
  # commits, or the command may run on another node. Polling is the durable
  # fallback.
  test "sends a domain event that never woke it, at its next poll", %{
    pubsub: pubsub,
    tasks: tasks
  } do
    poll_interval = 50
    {:ok, _result, [before]} = record([WireEvent.roster_changed()], pubsub)

    _stream =
      start_stream(tasks, just_before(before), pubsub: pubsub, poll_interval: poll_interval)

    [_before_message] = receive_events(1)

    {:ok, [unannounced]} =
      Repo.transact(fn ->
        {:ok, Outbox.append(Server.DomainEventsFixture.versioned([WireEvent.roster_changed()]))}
      end)

    expected_id = id_of(unannounced)

    assert [%{"id" => ^expected_id}] = receive_events(1)
  end

  # A proxy with an idle timeout would otherwise close a quiet stream, and
  # only a write tells the stream that its client has gone.
  test "sends a keep-alive comment when nothing was sent for the keep-alive interval",
       %{pubsub: pubsub, tasks: tasks} do
    keep_alive_interval = 50
    expected_comment = "keep-alive"
    {:ok, _result, [latest]} = record([WireEvent.roster_changed()], pubsub)

    _stream =
      start_stream(tasks, Position.of(latest),
        pubsub: pubsub,
        keep_alive_interval: keep_alive_interval
      )

    assert [%{"comment" => ^expected_comment}] =
             receive_messages(1, &Map.has_key?(&1, "comment"))
  end

  # Wake-ups that bring nothing to send (domain events of a type with no
  # DomainEvent variant, or a command whose domain events an earlier read
  # already sent) must not hold the keep-alive back: proxies only see writes.
  # Here every read of the outbox queues the next wake-up, so one is always
  # waiting when the stream looks for one.
  test "sends a keep-alive when nothing was sent for the keep-alive interval, however often it is woken",
       %{pubsub: pubsub, tasks: tasks, test: test} do
    keep_alive_interval = 50
    expected_comment = "keep-alive"
    {:ok, _result, [latest]} = record([WireEvent.roster_changed()], pubsub)
    :ok = wake_on_every_outbox_read(test, pubsub)

    _stream =
      start_stream(tasks, Position.of(latest),
        pubsub: pubsub,
        keep_alive_interval: keep_alive_interval
      )

    assert [%{"comment" => ^expected_comment}] =
             receive_messages(1, &Map.has_key?(&1, "comment"))
  end

  # Postgres restarting, or a pool checkout that times out, must not end the
  # stream with a crash: it keeps the connection, and the domain events come
  # once the outbox can be read again. Here another process holds the database
  # connection, so the stream's read waits in the pool's queue until the pool
  # drops it with a DBConnection.ConnectionError.
  test "keeps the stream open through a read the database could not serve, and sends the domain events once a read succeeds",
       %{pubsub: pubsub, tasks: tasks} do
    keep_alive_interval = 50
    expected_comment = "keep-alive"

    {[%{"id" => id}], log} =
      with_log(fn ->
        release = hold_connection()

        _stream =
          start_stream(tasks, Position.start(),
            pubsub: pubsub,
            keep_alive_interval: keep_alive_interval
          )

        [%{"comment" => ^expected_comment}] = receive_messages(1, &Map.has_key?(&1, "comment"))
        :ok = release.()
        {:ok, _result, [later]} = record([WireEvent.roster_changed()], pubsub)
        send(self(), {:later, later})
        receive_events(1)
      end)

    assert_received {:later, later}
    assert id == id_of(later)

    assert log =~ "domain event stream could not read the outbox after position 0-0"
    assert log =~ "connection not available and request was dropped from queue"
  end

  # A migration that renamed the outbox, or a role that lost its grant,
  # fails every read the same way. Keep-alives would make such a stream look
  # healthy while it sends nothing, so it ends with the error, which the
  # log shows, and the client reconnects. Here the outbox is renamed away,
  # inside the test's transaction.
  @tag :takes_a_table_away
  test "ends with the error when the outbox cannot be read for a reason reading again cannot fix",
       %{pubsub: pubsub, tasks: tasks} do
    end_wait = 2_000
    expected_code = :undefined_table

    {result, _log} =
      with_log(fn ->
        _renamed = Repo.query!("ALTER TABLE domain_events.outbox RENAME TO outbox_away")
        %{task: task} = start_stream(tasks, Position.start(), pubsub: pubsub)
        Task.yield(task, end_wait)
      end)

    assert {:exit, {%Postgrex.Error{postgres: %{code: ^expected_code}}, _stacktrace}} = result
  end

  # Bandit's connection process traps exits and is linked to more than its
  # supervisor: the PubSub registry partition its subscription registered
  # with links it too, and that partition stops with :shutdown when the
  # PubSub restarts. Only the parent's exit means the server stops.
  test "keeps streaming after an exit from a linked process that is not its parent",
       %{pubsub: pubsub, tasks: tasks} do
    shutdown = :shutdown
    %{task: task} = start_stream(tasks, Position.start(), pubsub: pubsub)
    [_retry] = receive_messages(1, &Map.has_key?(&1, "retry"))
    linked = spawn(fn -> :ok end)

    send(task.pid, {:EXIT, linked, shutdown})
    {:ok, _result, [later]} = record([WireEvent.roster_changed()], pubsub)
    expected_id = id_of(later)

    assert [%{"id" => ^expected_id}] = receive_events(1)
  end

  # The socket's port exits :normal, a registry partition restarts: a
  # connection that lives as long as the bot's would gather these exits in
  # its mailbox for good if the stream left them there.
  test "drops an exit from a linked process that is not its parent, so none piles up",
       %{pubsub: pubsub, tasks: tasks} do
    reason = :normal
    %{task: task} = start_stream(tasks, Position.start(), pubsub: pubsub)
    [_retry] = receive_messages(1, &Map.has_key?(&1, "retry"))
    linked = spawn(fn -> :ok end)

    send(task.pid, {:EXIT, linked, reason})
    # The wake-up queues behind the exit, so once its stream message arrives the
    # stream has taken the exit out of its mailbox, if it ever will.
    {:ok, _result, [_later]} = record([WireEvent.roster_changed()], pubsub)
    [_later_message] = receive_events(1)
    {:messages, messages} = Process.info(task.pid, :messages)

    refute Enum.any?(messages, &match?({:EXIT, _pid, _reason}, &1))
  end

  # The parent can exit for another reason than :shutdown: the connection
  # supervisor crashed, or was killed. The stream must still end, or it
  # would run on with no supervisor for as long as its client stays.
  test "ends the stream when its parent exits for a reason other than shutdown",
       %{pubsub: pubsub, tasks: tasks} do
    crash = :killed
    end_wait = 2_000
    %{task: task} = start_stream(tasks, Position.start(), pubsub: pubsub)
    [_retry] = receive_messages(1, &Map.has_key?(&1, "retry"))

    send(task.pid, {:EXIT, tasks, crash})

    assert {:ok, %Plug.Conn{}} = Task.yield(task, end_wait)
  end

  # A client that goes away is routine (the bot restarts, a deploy): the
  # stream ends without a crash or an error in the log.
  test "ends normally, logging nothing above info, once a write fails because the client has gone",
       %{pubsub: pubsub, tasks: tasks} do
    end_wait = 2_000
    {:ok, _result, [before]} = record([WireEvent.roster_changed()], pubsub)

    {result, log} =
      with_log(fn ->
        %{spy: spy, task: task} = start_stream(tasks, just_before(before), pubsub: pubsub)
        [_before_message] = receive_events(1)

        ChunkSpy.close(spy)
        {:ok, _result, _published} = record([WireEvent.roster_changed()], pubsub)

        Task.yield(task, end_wait)
      end)

    assert {:ok, %Plug.Conn{}} = result
    assert log == ""
  end

  describe "stream messages of a frozen Event" do
    # A consumer that restarted, or an overlapping one, does not know which
    # Events are frozen: the stream tells it, so it holds them back.
    @tag :capture_log
    test "sends a domain event about an Event frozen for the stream's consumer as an event: held message with its id and envelope",
         %{pubsub: pubsub, tasks: tasks} do
      consumer = "bot"
      gathering_id = Ecto.UUID.generate()
      first = WireEvent.new("RosterChanged", %{"event_id" => gathering_id})
      later = WireEvent.new("RosterChanged", %{"event_id" => gathering_id})
      {:ok, _result, [frozen_on, held]} = record([first, later], pubsub)
      error = "The domain event handler Bot.Notify failed: it returned :error"
      {:ok, _frozen} = FrozenEvents.freeze(consumer, Position.of(frozen_on), gathering_id, error)

      expected = %{
        "event" => "held",
        "id" => id_of(held),
        "data" => %{
          "type" => later.type,
          "id" => held.event_id,
          "event_id" => gathering_id,
          "event_version" => held.event_version,
          "occurred_at" => DateTime.to_iso8601(held.occurred_at),
          "data" => later.payload
        }
      }

      _stream = start_stream(tasks, Position.of(frozen_on), pubsub: pubsub, consumer: consumer)

      assert receive_events(1) == [expected]
    end

    # A domain event whose transaction took its ID before that of a domain
    # event the Event recorded first reaches the stream first: the stream
    # tells the consumer to hold it back, so the server restores the order.
    test "sends a domain event about an Event that a lower Event version follows as an event: held message",
         %{pubsub: pubsub, tasks: tasks} do
      consumer = "bot"
      gathering_id = Ecto.UUID.generate()
      later_version = 2
      earlier_version = 1
      payload = %{"event_id" => gathering_id}

      {:ok, _result, [early, awaited]} =
        record(
          [
            VersionedDomainEvent.new(
              WireEvent.new("AttendanceConfirmed", payload),
              later_version
            ),
            VersionedDomainEvent.new(WireEvent.new("RosterChanged", payload), earlier_version)
          ],
          pubsub
        )

      expected_kinds = [{id_of(early), "held"}, {id_of(awaited), nil}]

      _stream = start_stream(tasks, just_before(early), pubsub: pubsub, consumer: consumer)

      assert Enum.map(receive_events(2), &{&1["id"], &1["event"]}) == expected_kinds
    end

    # Nothing else would redraw the Event once it resumed: the stream tells
    # the consumer, once, with no id, so no position moves.
    @tag :capture_log
    test "sends an event: resumed message with no id, naming the Event, once its frozen Event resumed",
         %{pubsub: pubsub, tasks: tasks} do
      consumer = "bot"
      gathering_id = Ecto.UUID.generate()
      event = WireEvent.new("RosterChanged", %{"event_id" => gathering_id})
      {:ok, _result, [frozen_on]} = record([event], pubsub)
      position = Position.of(frozen_on)
      error = "The domain event handler Bot.Notify failed: it returned :error"
      spec = ServerWeb.ApiSpec.spec()
      {:ok, frozen} = FrozenEvents.freeze(consumer, position, gathering_id, error)
      1 = FrozenEvents.retry_due(frozen.next_retry_at, pubsub: pubsub)
      [_claimed] = ParkedStreamMessages.claim_replays(consumer)
      :ok = ParkedStreamMessages.report_replay(consumer, position, 1, :handled, pubsub: pubsub)
      expected = %{"event" => "resumed", "data" => %{"event_id" => gathering_id}}

      _stream = start_stream(tasks, position, pubsub: pubsub, consumer: consumer)

      [message] = receive_events(1)

      assert message == expected
      assert_schema(message["data"], "FrozenEventResumeNotice", spec)
    end

    # As replays are: claimed before it is written, a resume notice goes
    # back unsent once the client has gone, so the consumer's next stream
    # sends it.
    @tag :capture_log
    test "gives back a resume notice it claimed but could not write once the client has gone",
         %{pubsub: pubsub, tasks: tasks} do
      consumer = "bot"
      gathering_id = Ecto.UUID.generate()
      event = WireEvent.new("RosterChanged", %{"event_id" => gathering_id})
      {:ok, _result, [frozen_on]} = record([event], pubsub)
      position = Position.of(frozen_on)
      error = "The domain event handler Bot.Notify failed: it returned :error"
      {:ok, frozen} = FrozenEvents.freeze(consumer, position, gathering_id, error)
      1 = FrozenEvents.retry_due(frozen.next_retry_at, pubsub: pubsub)
      [_claimed] = ParkedStreamMessages.claim_replays(consumer)
      %{spy: spy, task: task} = start_stream(tasks, position, pubsub: pubsub, consumer: consumer)
      assert_receive {:chunk_spy, :chunk, _retry}, @receive_wait
      :ok = ChunkSpy.close(spy)

      :ok = ParkedStreamMessages.report_replay(consumer, position, 1, :handled, pubsub: pubsub)

      assert {:ok, %Plug.Conn{}} = Task.yield(task, @receive_wait)
      assert FrozenEvents.claim_resumes(consumer) == [{frozen.id, gathering_id}]
    end
  end

  describe "replays of parked stream messages" do
    # Out of the stream's order: no id, so no client's Last-Event-ID moves.
    @tag :capture_log
    test "sends a replay asked for the stream's consumer as an event: replay message with no id and its replay number",
         %{pubsub: pubsub, tasks: tasks} do
      consumer = "bot"
      event = WireEvent.roster_changed()
      {:ok, _result, [parked]} = record([event], pubsub)
      position = Position.of(parked)
      spec = ServerWeb.ApiSpec.spec()
      _record = ParkedStreamMessages.park(consumer, position, "** (RuntimeError) boom", 3)
      {:ok, _replaying} = ParkedStreamMessages.replay(consumer, position, "ada", pubsub: pubsub)

      expected_replay = 1

      expected = %{
        "event" => "replay",
        "data" => %{
          "position" => id_of(parked),
          "replay" => expected_replay,
          "domain_event" => %{
            "type" => event.type,
            "id" => parked.event_id,
            "event_id" => event.payload["event_id"],
            "event_version" => parked.event_version,
            "occurred_at" => DateTime.to_iso8601(parked.occurred_at),
            "data" => event.payload
          }
        }
      }

      _stream = start_stream(tasks, position, pubsub: pubsub, consumer: consumer)

      [message] = receive_events(1)

      assert message == expected
      assert_schema(message["data"], "ParkedStreamMessageReplay", spec)
    end

    # The web app's stream never hands on the bot's parked stream messages.
    @tag :capture_log
    test "sends no replay asked for another consumer", %{pubsub: pubsub, tasks: tasks} do
      {:ok, _result, [parked]} = record([WireEvent.roster_changed()], pubsub)
      position = Position.of(parked)
      _record = ParkedStreamMessages.park("bot", position, "** (RuntimeError) boom", 3)
      {:ok, _replaying} = ParkedStreamMessages.replay("bot", position, "ada", pubsub: pubsub)
      {:ok, _result, [later]} = record([WireEvent.roster_changed()], pubsub)

      _stream = start_stream(tasks, position, pubsub: pubsub, consumer: "web")

      assert [%{"id" => id_of(later)}] ==
               Enum.map(
                 receive_messages(1, &Map.has_key?(&1, "data")),
                 &Map.take(&1, ["id", "event"])
               )
    end

    # Each request is sent once: a later read finds it claimed.
    @tag :capture_log
    test "sends a replay once, however often the stream reads again", %{
      pubsub: pubsub,
      tasks: tasks
    } do
      consumer = "bot"
      {:ok, _result, [parked]} = record([WireEvent.roster_changed()], pubsub)
      position = Position.of(parked)
      _record = ParkedStreamMessages.park(consumer, position, "** (RuntimeError) boom", 3)
      {:ok, _replaying} = ParkedStreamMessages.replay(consumer, position, "ada", pubsub: pubsub)
      _stream = start_stream(tasks, position, pubsub: pubsub, consumer: consumer)
      [%{"event" => "replay"}] = receive_events(1)

      :ok = Announcer.announce(pubsub: pubsub)
      {:ok, _result, [later]} = record([WireEvent.roster_changed()], pubsub)

      assert [%{"id" => id_of(later)}] ==
               Enum.map(receive_events(1), &Map.take(&1, ["id", "event"]))
    end

    # The stream claims its replays before it writes them: once the client
    # has gone, the ones not written go back unsent, so the consumer's next
    # stream sends them.
    @tag :capture_log
    test "gives back the replays it claimed but could not write once the client has gone", %{
      pubsub: pubsub,
      tasks: tasks
    } do
      consumer = "bot"

      {:ok, _result, [first, second]} =
        record([WireEvent.roster_changed(), WireEvent.roster_changed()], pubsub)

      positions = [Position.of(first), Position.of(second)]
      expected = [{"replaying", nil}, {"replaying", nil}]

      for position <- positions,
          do: {_record, _notices} = ParkedStreamMessages.park(consumer, position, "boom", 3)

      %{spy: spy, task: task} =
        start_stream(tasks, Position.of(second), pubsub: pubsub, consumer: consumer)

      assert_receive {:chunk_spy, :chunk, _retry}, @receive_wait
      :ok = ChunkSpy.close(spy)

      for position <- positions,
          do:
            {:ok, _replaying} =
              ParkedStreamMessages.replay(consumer, position, "ada", pubsub: pubsub)

      assert {:ok, %Plug.Conn{}} = Task.yield(task, @receive_wait)

      assert Enum.map(
               ParkedStreamMessages.list(consumer: consumer),
               &{&1.status, &1.replay_sent_at}
             ) ==
               expected
    end

    # The claim has committed when the client is found gone; Postgres
    # restarting, or a pool checkout timing out, at that moment must not
    # crash the stream with the claims stuck and nothing said. Here another
    # process holds the database connection from the claim on, so the give
    # back waits in the pool's queue until the pool drops it.
    test "ends without a crash, and warns that the replays stay claimed, when the database is away as it gives them back",
         %{pubsub: pubsub, tasks: tasks, test: test} do
      consumer = "bot"
      end_wait = 5_000
      {:ok, _result, [parked]} = record([WireEvent.roster_changed()], pubsub)
      position = Position.of(parked)
      token = id_of(parked)
      {_record, _notices} = ParkedStreamMessages.park(consumer, position, "boom", 3)

      %{spy: spy, task: task} =
        start_stream(tasks, position, pubsub: pubsub, consumer: consumer)

      assert_receive {:chunk_spy, :chunk, _retry}, @receive_wait
      :ok = ChunkSpy.close(spy)
      pause_after_claim(test)

      {result, log} =
        with_log(fn ->
          {:ok, _replaying} =
            ParkedStreamMessages.replay(consumer, position, "ada", pubsub: pubsub)

          release = hold_connection_after_claim()
          result = Task.yield(task, end_wait)
          :ok = release.()
          result
        end)

      assert {:ok, %Plug.Conn{}} = result

      assert log =~
               "could not give back the replays at positions #{token} of consumer #{consumer}"

      assert log =~ "a Janus admin can ask for them again"
    end

    # replay/4 refuses a row the stream never sends, so this takes a replay
    # asked for before it did (a server older than that check): its
    # internal payload is never put on the wire.
    @tag :capture_log
    test "sends no replay of an outbox row with no DomainEvent variant, and opens its record again with why",
         %{pubsub: pubsub, tasks: tasks} do
      consumer = "bot"
      {:ok, _result, [internal]} = record([WireEvent.new("ForumChannelSet", %{})], pubsub)
      position = Position.of(internal)
      expected_error = ParkedStreamMessages.why_refused(:not_a_domain_event)
      {_record, _notices} = ParkedStreamMessages.park(consumer, position, "boom", 3)

      {1, _rows} =
        Repo.update_all(
          from(parked in Server.DomainEvents.ParkedStreamMessageRow,
            where: parked.consumer == ^consumer
          ),
          set: [status: "replaying", replays: 1]
        )

      _stream = start_stream(tasks, position, pubsub: pubsub, consumer: consumer)
      {:ok, _result, [later]} = record([WireEvent.roster_changed()], pubsub)

      assert [%{"id" => id_of(later)}] ==
               Enum.map(receive_events(1), &Map.take(&1, ["id", "event"]))

      [reopened] = ParkedStreamMessages.list(consumer: consumer)
      assert {reopened.status, reopened.last_replay_error} == {"open", expected_error}
    end

    # As for the give back: the claim has committed when the stream opens
    # the record again, and a database away at that moment must not crash
    # the stream with the claim stuck and nothing said. The stream goes on.
    test "goes on, and warns that the replay stays claimed, when the database is away as it opens an unsendable replay's record again",
         %{pubsub: pubsub, tasks: tasks, test: test} do
      consumer = "bot"
      {:ok, _result, [internal]} = record([WireEvent.new("ForumChannelSet", %{})], pubsub)
      position = Position.of(internal)
      token = id_of(internal)
      keep_alive_interval = 50
      {_record, _notices} = ParkedStreamMessages.park(consumer, position, "boom", 3)
      pause_after_claim(test)

      {1, _rows} =
        Repo.update_all(
          from(parked in Server.DomainEvents.ParkedStreamMessageRow,
            where: parked.consumer == ^consumer
          ),
          set: [status: "replaying", replays: 1]
        )

      {[%{"id" => id}], log} =
        with_log(fn ->
          _stream =
            start_stream(tasks, position,
              pubsub: pubsub,
              consumer: consumer,
              keep_alive_interval: keep_alive_interval
            )

          release = hold_connection_after_claim()
          [%{"comment" => _}] = receive_messages(1, &Map.has_key?(&1, "comment"))
          :ok = release.()
          {:ok, _result, [later]} = record([WireEvent.roster_changed()], pubsub)
          send(self(), {:later, later})
          receive_events(1)
        end)

      assert_received {:later, later}
      assert id == id_of(later)

      assert log =~
               "could not open again the replays at positions #{token} of consumer #{consumer}"
    end

    # The old and the new bot of a deploy overlap: one of them gets it.
    @tag :capture_log
    test "sends a replay to one of two streams of its consumer", %{pubsub: pubsub, tasks: tasks} do
      consumer = "bot"
      {:ok, _result, [parked]} = record([WireEvent.roster_changed()], pubsub)
      position = Position.of(parked)
      _record = ParkedStreamMessages.park(consumer, position, "** (RuntimeError) boom", 3)
      _first = start_stream(tasks, position, pubsub: pubsub, consumer: consumer)
      _second = start_stream(tasks, position, pubsub: pubsub, consumer: consumer)
      {:ok, _replaying} = ParkedStreamMessages.replay(consumer, position, "ada", pubsub: pubsub)
      {:ok, _result, [later]} = record([WireEvent.roster_changed()], pubsub)
      expected_replays = 1

      messages = receive_events(3)

      assert Enum.count(messages, &(&1["event"] == "replay")) == expected_replays
      assert Enum.count(messages, &(&1["id"] == id_of(later))) == 2
    end
  end

  # A PubSub of the test's own, named after the test, so no other command
  # wakes its stream.
  defp start_pubsub(test) do
    _pid = start_supervised!({Phoenix.PubSub, name: test})
    test
  end

  # Each query on the outbox announces new domain events, from the reading
  # process, so the wake-up is queued before that read has even returned.
  defp wake_on_every_outbox_read(test, pubsub) do
    query_event = [:server, :repo, :query]

    :ok =
      :telemetry.attach(
        test,
        query_event,
        fn _event, _measurements, metadata, _config ->
          _woken = metadata.source == "outbox" and Announcer.announce(pubsub: pubsub)
        end,
        nil
      )

    on_exit(fn -> :telemetry.detach(test) end)
  end

  # Makes the stream that claims replays wait, right after its claim
  # committed, until the test lets it go (hold_connection_after_claim/0), so
  # the test can take the database away between the claim and what follows.
  defp pause_after_claim(test) do
    test_pid = self()
    query_event = [:server, :repo, :query]

    :ok =
      :telemetry.attach(
        test,
        query_event,
        fn _event, _measurements, metadata, _config ->
          with true <- self() != test_pid,
               true <- metadata.query =~ "WITH claimed",
               {:ok, %{num_rows: claimed}} when claimed > 0 <- metadata.result do
            :telemetry.detach(test)
            send(test_pid, {:claimed, self()})

            receive do
              :go_on -> :ok
            end
          end
        end,
        nil
      )

    on_exit(fn -> :telemetry.detach(test) end)
  end

  # Once the stream has claimed (pause_after_claim/1), holds the database
  # connection and lets the stream go on, so its next query waits in the
  # pool's queue until the pool drops it. What the stream wrote before its
  # claim is dropped, so the next message the test receives came after.
  defp hold_connection_after_claim do
    assert_receive {:claimed, stream}, @receive_wait
    :ok = drop_chunks()
    release = hold_connection()
    send(stream, :go_on)
    release
  end

  defp drop_chunks do
    receive do
      {:chunk_spy, :chunk, _data} -> drop_chunks()
    after
      0 -> :ok
    end
  end

  # Holds the test's database connection in a process of its own until the
  # returned function releases it. Meanwhile a query from any other process
  # waits in the pool's queue, which drops it after about a second.
  defp hold_connection do
    test = self()

    holder =
      spawn_link(fn ->
        Repo.checkout(fn ->
          send(test, {:holding, self()})

          receive do
            :release -> :ok
          end
        end)

        send(test, {:released, self()})
      end)

    assert_receive {:holding, ^holder}, @receive_wait

    fn ->
      send(holder, :release)
      assert_receive {:released, ^holder}, @receive_wait
      :ok
    end
  end

  # The position the stream sends as the SSE id of a recorded domain event.
  defp id_of(published), do: StreamPosition.event_id(Position.of(published))

  # The position just before a recorded domain event, so the stream starts with
  # it.
  defp just_before(published),
    do: %Position{transaction_id: published.transaction_id, sequence: published.sequence - 1}

  defp record(events, pubsub),
    do:
      DomainEvents.transact(
        fn -> {:ok, :recorded, Server.DomainEventsFixture.versioned(events)} end,
        pubsub: pubsub
      )

  # Runs the stream in a task, on a connection that reports to the test, with
  # no poll or keep-alive unless the test asks for one. The task shares the
  # test's sandbox connection through its callers.
  defp start_stream(tasks, after_position, opts) do
    spy = ChunkSpy.new()
    opts = Keyword.merge([poll_interval: @quiet, keep_alive_interval: @quiet], opts)

    task =
      Task.Supervisor.async_nolink(tasks, fn ->
        spy |> ChunkSpy.conn(@path) |> DomainEventStream.serve(after_position, opts)
      end)

    %{spy: spy, task: task}
  end

  # The next `count` stream messages that carry a domain event, their data
  # decoded.
  defp receive_events(count) do
    count
    |> receive_messages(&Map.has_key?(&1, "data"))
    |> Enum.map(&Map.update!(&1, "data", fn data -> JSON.decode!(data) end))
  end

  # The next `count` messages that satisfy `keep?`, in order.
  defp receive_messages(count, keep?), do: receive_messages(count, keep?, "", [])

  defp receive_messages(count, _keep?, _buffer, kept) when length(kept) >= count,
    do: Enum.take(kept, count)

  defp receive_messages(count, keep?, buffer, kept) do
    assert_receive {:chunk_spy, :chunk, data}, @receive_wait
    {messages, rest} = Sse.parse(buffer <> data)
    receive_messages(count, keep?, rest, kept ++ Enum.filter(messages, keep?))
  end
end
