defmodule Server.DomainEvents.ParkedStreamMessagesTest do
  use Server.DataCase, async: true

  # Parking and refusing log errors and warnings, which the tests that
  # check them capture themselves.
  @moduletag :capture_log

  import ExUnit.CaptureLog

  alias Server.DomainEvents.{Feed, Outbox, ParkedStreamMessageRow, ParkedStreamMessages, Position}
  alias Server.DomainEventsFixture.WireEvent

  @error "** (RuntimeError) the stream could not get past it"
  @crashes 3
  @janus_admin "ada"
  @reason "the decode bug is fixed in the next release, and the roster is right already"

  describe "park/4" do
    # Record, don't reconstruct: once the record is closed, retention may
    # delete the outbox row, and the record must still say what it was.
    test "copies the domain event type, the envelope ID, the Event it is about and its Event version from the outbox row" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      published = record!(WireEvent.new("RosterChanged", %{"event_id" => gathering_id}))
      expected = {"RosterChanged", published.event_id, gathering_id, published.event_version}

      {parked, _notices} =
        ParkedStreamMessages.park(consumer, Position.of(published), @error, @crashes)

      assert {parked.type, parked.envelope_id, parked.event_id, parked.event_version} == expected
    end

    # Every payload about an Event names it event_id, as a UUID; a domain
    # event about none, or one whose event_id is something else, is about
    # no Event.
    for {label, payload} <- [
          {"no event_id", %{"forum_channel_id" => "1234"}},
          {"an event_id that is no UUID", %{"event_id" => 42}},
          {"an event_id string that is no UUID", %{"event_id" => "the summer party"}}
        ] do
      test "records no Event for a payload with #{label}" do
        consumer = unique_consumer()
        published = record!(WireEvent.new("ForumChannelSet", unquote(Macro.escape(payload))))

        {parked, _notices} =
          ParkedStreamMessages.park(consumer, Position.of(published), @error, @crashes)

        assert parked.event_id == nil
      end
    end
  end

  describe "park/4, at a position parked before" do
    # A dismissed stream message crashes the stream again once a restore
    # brought its consumer's checkpoint back before it: one record per
    # consumer and position, reopened with the new crash.
    test "reopens the record, with the new error and crash count, and keeps its count of replays" do
      consumer = unique_consumer()
      published = record!(WireEvent.roster_changed())
      position = Position.of(published)
      new_error = "** (KeyError) key :event_id not found"
      new_crashes = 4
      {first, _notices} = ParkedStreamMessages.park(consumer, position, @error, @crashes)
      closed_at = DateTime.utc_now()

      {1, _rows} =
        Repo.update_all(
          from(parked in ParkedStreamMessageRow, where: parked.id == ^first.id),
          set: [status: "dismissed", closed_at: closed_at, replays: 1]
        )

      {reopened, _notices} = ParkedStreamMessages.park(consumer, position, new_error, new_crashes)

      assert {reopened.id, reopened.status, reopened.error, reopened.crashes, reopened.replays,
              reopened.closed_at} == {first.id, "open", new_error, new_crashes, 1, nil}

      assert DateTime.compare(reopened.parked_at, first.parked_at) == :gt
    end
  end

  describe "park/4, at a position dismissed" do
    # A restore brings the consumer's checkpoint back before a stream
    # message a Janus admin dismissed, and it crashes there again: the
    # dismissal stays on the record for the audit trail, so whoever looks
    # at it again sees it was analyzed once, by whom and why.
    test "opens the record again and keeps who dismissed it and why" do
      consumer = unique_consumer()
      published = record!(WireEvent.roster_changed())
      position = Position.of(published)
      {_parked, _notices} = ParkedStreamMessages.park(consumer, position, @error, @crashes)
      {:ok, _dismissed} = ParkedStreamMessages.dismiss(consumer, position, @janus_admin, @reason)

      {reparked, _notices} = ParkedStreamMessages.park(consumer, position, @error, @crashes)

      assert {reparked.status, reparked.closed_at, reparked.dismissed_by,
              reparked.dismissal_reason} == {"open", nil, @janus_admin, @reason}
    end
  end

  describe "park/4, at a position replayed" do
    # A restore brings the consumer's checkpoint back before a stream
    # message a Janus admin replayed, and it crashes there again: who asked
    # for that replay, and when, stays on the record.
    test "keeps who asked for the last replay, when, and when it was sent" do
      consumer = unique_consumer()
      published = record!(WireEvent.roster_changed())
      position = Position.of(published)
      {_parked, _notices} = ParkedStreamMessages.park(consumer, position, @error, @crashes)
      {:ok, _replaying} = ParkedStreamMessages.replay(consumer, position, @janus_admin)
      [_claimed] = ParkedStreamMessages.claim_replays(consumer)
      :ok = ParkedStreamMessages.report_replay(consumer, position, 1, :handled)
      replayed = Repo.get_by!(ParkedStreamMessageRow, consumer: consumer)

      {reparked, _notices} = ParkedStreamMessages.park(consumer, position, @error, @crashes)

      assert {reparked.status, reparked.replay_requested_at, reparked.replay_requested_by,
              reparked.replay_sent_at} ==
               {"open", replayed.replay_requested_at, @janus_admin, replayed.replay_sent_at}
    end
  end

  describe "park/4, at a position replaying" do
    # A restore or a checkpoint reset sends the consumer back before a
    # stream message a Janus admin asked to replay, and it crashes there
    # again: the record opens again, and the pending replay is dropped, so
    # no stream sends it and no outcome is expected.
    test "clears the pending replay and keeps the history of replays" do
      consumer = unique_consumer()
      published = record!(WireEvent.roster_changed())
      position = Position.of(published)
      replay_error = "the replay is of type RosterChanged, which this bot does not know yet"
      {_parked, _notices} = ParkedStreamMessages.park(consumer, position, @error, @crashes)
      {:ok, _replaying} = ParkedStreamMessages.replay(consumer, position, @janus_admin)
      :ok = ParkedStreamMessages.report_replay(consumer, position, 1, {:failed, replay_error})
      {:ok, _replaying} = ParkedStreamMessages.replay(consumer, position, @janus_admin)
      [_claimed] = ParkedStreamMessages.claim_replays(consumer)

      {reparked, _notices} = ParkedStreamMessages.park(consumer, position, @error, @crashes)

      assert {reparked.status, reparked.replay_requested_at, reparked.replay_requested_by,
              reparked.replay_sent_at, reparked.replays, reparked.last_replay_error} ==
               {"open", nil, nil, nil, 2, replay_error}
    end

    test "warns, once the parking committed, that the pending replay was dropped and must be asked for again" do
      consumer = unique_consumer()
      published = record!(WireEvent.roster_changed())
      position = Position.of(published)
      {_parked, _notices} = ParkedStreamMessages.park(consumer, position, @error, @crashes)
      {:ok, _replaying} = ParkedStreamMessages.replay(consumer, position, @janus_admin)

      expected_warning =
        "[warning] parked the stream message at position #{Position.to_string(position)} of " <>
          "consumer #{consumer} again while it was replaying: the replay Janus admin " <>
          "#{@janus_admin} asked for is dropped, so ask for it again once the cause is fixed"

      {reparked, notices} = ParkedStreamMessages.park(consumer, position, @error, @crashes)
      log = capture_log(fn -> ParkedStreamMessages.announce_parked(reparked, notices) end)

      assert log =~ expected_warning
    end

    # Sent, the replay is no longer the server's to drop: the consumer may
    # still be handling it, and its outcome then finds the record open.
    test "warns, once the parking committed, that a replay already sent may still be handled and its outcome refused" do
      consumer = unique_consumer()
      published = record!(WireEvent.roster_changed())
      position = Position.of(published)
      {_parked, _notices} = ParkedStreamMessages.park(consumer, position, @error, @crashes)
      {:ok, _replaying} = ParkedStreamMessages.replay(consumer, position, @janus_admin)
      [_claimed] = ParkedStreamMessages.claim_replays(consumer)

      expected_warning =
        "[warning] parked the stream message at position #{Position.to_string(position)} of " <>
          "consumer #{consumer} again while it was replaying: the replay Janus admin " <>
          "#{@janus_admin} asked for was sent at "

      expected_consequence =
        "the consumer may still handle it, and its outcome will be refused. Ask for it again " <>
          "once the cause is fixed, knowing the consumer may then handle it twice"

      {reparked, notices} = ParkedStreamMessages.park(consumer, position, @error, @crashes)
      log = capture_log(fn -> ParkedStreamMessages.announce_parked(reparked, notices) end)

      assert log =~ expected_warning
      assert log =~ expected_consequence
    end
  end

  describe "park/4, with no outbox row at the position" do
    # The consumer's checkpoint holds retention back from the row it is
    # handling, so this takes a consumer that reports a position it was
    # never sent, or one that read without a checkpoint while retention
    # deleted the row under it.
    test "parks it without a type, an envelope ID or an Event, and warns" do
      consumer = unique_consumer()
      position = %Position{transaction_id: 742, sequence: 18}

      expected_warning =
        "[warning] parked the stream message at position 742-18 for consumer #{consumer}, " <>
          "but the outbox holds no row there: its domain event type, envelope ID and Event " <>
          "are unknown"

      {parked, notices} = ParkedStreamMessages.park(consumer, position, @error, @crashes)
      log = capture_log(fn -> ParkedStreamMessages.announce_parked(parked, notices) end)

      assert {parked.type, parked.envelope_id, parked.event_id} == {nil, nil, nil}
      assert log =~ expected_warning
    end

    # Logged after the commit, as every other log of parking: a rollback
    # must not leave a line saying the stream message was parked.
    test "warns nothing when the transaction that parked it rolls back" do
      consumer = unique_consumer()
      position = %Position{transaction_id: 742, sequence: 18}
      unexpected_warning = "but the outbox holds no row there"

      log =
        capture_log(fn ->
          {:error, :rolled_back} =
            Repo.transact(fn ->
              _parked = ParkedStreamMessages.park(consumer, position, @error, @crashes)
              {:error, :rolled_back}
            end)
        end)

      refute log =~ unexpected_warning
    end
  end

  describe "dismiss/4" do
    # Dismissing never deletes: the record stays, closed, for the audit
    # trail, and the outbox row goes later by normal retention.
    test "closes the record as dismissed, with who dismissed it, when and why" do
      consumer = unique_consumer()
      position = park!(consumer)

      {:ok, dismissed} = ParkedStreamMessages.dismiss(consumer, position, @janus_admin, @reason)

      assert {dismissed.status, dismissed.dismissed_by, dismissed.dismissal_reason} ==
               {"dismissed", @janus_admin, @reason}

      assert %DateTime{} = dismissed.closed_at
    end
  end

  describe "dismiss/4, refused" do
    test "refuses a position the consumer has no parked stream message at" do
      consumer = unique_consumer()
      position = %Position{transaction_id: 742, sequence: 18}

      refusal = ParkedStreamMessages.dismiss(consumer, position, @janus_admin, @reason)

      assert refusal == {:error, :not_parked}
    end

    # A closed record keeps who closed it and why, for the audit trail.
    test "refuses a parked stream message already dismissed, keeping who dismissed it" do
      consumer = unique_consumer()
      position = park!(consumer)
      other_janus_admin = "grace"
      {:ok, _dismissed} = ParkedStreamMessages.dismiss(consumer, position, @janus_admin, @reason)

      refusal = ParkedStreamMessages.dismiss(consumer, position, other_janus_admin, @reason)

      [record] = ParkedStreamMessages.list(consumer: consumer, include_closed: true)

      assert {refusal, record.dismissed_by} ==
               {{:error, {:closed, "dismissed"}}, @janus_admin}
    end
  end

  describe "dismiss/4, without a name or a reason" do
    # The record must say who dismissed it and why.
    for {label, janus_admin, reason, expected_refusal} <- [
          {"a reason", "ada", "", :no_reason},
          {"a reason other than blanks", "ada", "  ", :no_reason},
          {"the Janus admin's name", "", "fixed", :no_janus_admin}
        ] do
      test "refuses a dismissal without #{label}, leaving the record open" do
        consumer = unique_consumer()
        position = park!(consumer)

        refusal =
          ParkedStreamMessages.dismiss(consumer, position, unquote(janus_admin), unquote(reason))

        assert {refusal, hd(ParkedStreamMessages.list(consumer: consumer)).status} ==
                 {{:error, unquote(expected_refusal)}, "open"}
      end
    end
  end

  describe "replay/4" do
    # Out of the stream's order, without moving any checkpoint: the
    # consumer's stream sends it once it claims the request.
    test "marks the record replaying, with who asked and when, and counts the replay" do
      consumer = unique_consumer()
      position = park!(consumer)

      {:ok, replaying} = ParkedStreamMessages.replay(consumer, position, @janus_admin)

      assert {replaying.status, replaying.replay_requested_by, replaying.replays,
              replaying.replay_sent_at} == {"replaying", @janus_admin, 1, nil}

      assert %DateTime{} = replaying.replay_requested_at
    end
  end

  describe "replay/4, refused" do
    test "refuses a parked stream message already closed" do
      consumer = unique_consumer()
      position = park!(consumer)
      {:ok, _dismissed} = ParkedStreamMessages.dismiss(consumer, position, @janus_admin, @reason)

      refusal = ParkedStreamMessages.replay(consumer, position, @janus_admin)

      assert refusal == {:error, {:closed, "dismissed"}}
    end

    test "refuses a position the consumer has no parked stream message at" do
      consumer = unique_consumer()
      position = %Position{transaction_id: 742, sequence: 18}

      refusal = ParkedStreamMessages.replay(consumer, position, @janus_admin)

      assert refusal == {:error, :not_parked}
    end

    # Retention keeps the row of an open parked stream message, so this
    # takes a record parked without one (see park/4), or a row deleted by
    # hand: there is nothing to hand on.
    @tag :capture_log
    test "refuses a parked stream message whose outbox row is gone, leaving it open" do
      consumer = unique_consumer()
      position = %Position{transaction_id: 742, sequence: 18}
      _parked = ParkedStreamMessages.park(consumer, position, @error, @crashes)

      refusal = ParkedStreamMessages.replay(consumer, position, @janus_admin)

      assert {refusal, hd(ParkedStreamMessages.list(consumer: consumer)).status} ==
               {{:error, :outbox_row_gone}, "open"}
    end

    # The stream never sends a row whose type has no DomainEvent variant: it
    # sends an id with no data past it, and a crash while saving that id is
    # parked at that row's position. Its payload is no consumer's to read.
    test "refuses a parked stream message whose outbox row is no domain event the stream sends, leaving it open" do
      consumer = unique_consumer()
      internal = record!(WireEvent.new("ForumChannelSet", %{"forum_channel_id" => "1234"}))
      position = Position.of(internal)
      {_parked, _notices} = ParkedStreamMessages.park(consumer, position, @error, @crashes)

      refusal = ParkedStreamMessages.replay(consumer, position, @janus_admin)

      assert {refusal, hd(ParkedStreamMessages.list(consumer: consumer)).status} ==
               {{:error, :not_a_domain_event}, "open"}
    end
  end

  describe "why_refused/1" do
    # A Janus admin reads the refusal of a head not ready yet in the log
    # and in what bin/server eval prints: it names the version awaited and
    # what to do instead of replaying.
    test "says a head not ready yet waits for the lower Event version named, and what to do" do
      awaited_version = 1

      expected =
        "its Event waits for its Event version 1, which lies past the consumer's checkpoint: " <>
          "a replay now would hand this stream message on before that lower version, so let " <>
          "the consumer reach it, after which the server replays the head itself, or dismiss " <>
          "the head"

      assert ParkedStreamMessages.why_refused({:not_ready, awaited_version}) == expected
    end
  end

  describe "replay/4, waking the stream" do
    # The consumer's stream checks for replays on every read: the wake-up
    # it already listens to makes it read at once, rather than at its
    # next poll.
    test "wakes the readers of the outbox once the request has committed", %{test: test} do
      _pid = start_supervised!({Phoenix.PubSub, name: test})
      :ok = Feed.subscribe(pubsub: test)
      consumer = unique_consumer()
      position = park!(consumer)

      {:ok, _replaying} =
        ParkedStreamMessages.replay(consumer, position, @janus_admin, pubsub: test)

      assert_receive {Feed, :appended}
    end
  end

  describe "replay/4, without waking" do
    # bin/server eval runs in a VM of its own, whose PubSub reaches no
    # running server: the stream picks the request up at its next poll.
    test "wakes no reader when told not to", %{test: test} do
      _pid = start_supervised!({Phoenix.PubSub, name: test})
      :ok = Feed.subscribe(pubsub: test)
      consumer = unique_consumer()
      position = park!(consumer)

      {:ok, _replaying} =
        ParkedStreamMessages.replay(consumer, position, @janus_admin, pubsub: test, wake: false)

      refute_received {Feed, :appended}
    end
  end

  describe "replay/4, again" do
    # A replay that got no outcome (the connection dropped before the
    # consumer reported it) can be asked for again.
    test "asks again for the replay of a parked stream message still replaying" do
      consumer = unique_consumer()
      position = park!(consumer)
      {:ok, _replaying} = ParkedStreamMessages.replay(consumer, position, @janus_admin)

      {:ok, replaying} = ParkedStreamMessages.replay(consumer, position, @janus_admin)

      assert {replaying.status, replaying.replays} == {"replaying", 2}
    end

    # The consumer may still be handling the replay sent before: asking
    # again may hand the stream message on twice, which the Janus admin is
    # told.
    test "says when the replay it replaces was sent and got no outcome yet" do
      consumer = unique_consumer()
      position = park!(consumer)
      {:ok, _replaying} = ParkedStreamMessages.replay(consumer, position, @janus_admin)
      [_claimed] = ParkedStreamMessages.claim_replays(consumer)
      [sent] = ParkedStreamMessages.list(consumer: consumer)

      {:ok, replaying} = ParkedStreamMessages.replay(consumer, position, @janus_admin)

      assert replaying.unanswered_replay_sent_at == sent.replay_sent_at
    end
  end

  describe "replay/4, without a name" do
    test "refuses a replay without the Janus admin's name, leaving the record open" do
      consumer = unique_consumer()
      position = park!(consumer)
      no_name = " "

      refusal = ParkedStreamMessages.replay(consumer, position, no_name)

      assert {refusal, hd(ParkedStreamMessages.list(consumer: consumer)).status} ==
               {{:error, :no_janus_admin}, "open"}
    end
  end

  describe "claim_replays/1" do
    # The consumer's stream sends what it claims, and only that.
    test "returns the outbox rows of the consumer's replays asked for, and marks them sent" do
      consumer = unique_consumer()
      other_consumer = unique_consumer()
      replayed = park!(consumer)
      _not_replayed = park!(consumer)
      others = park!(other_consumer)
      {:ok, _replaying} = ParkedStreamMessages.replay(consumer, replayed, @janus_admin)
      {:ok, _replaying} = ParkedStreamMessages.replay(other_consumer, others, @janus_admin)

      claimed = ParkedStreamMessages.claim_replays(consumer)

      [record | _not_replayed] = ParkedStreamMessages.list(consumer: consumer)

      assert {Enum.map(claimed, &Position.of(&1.event)), record.status} ==
               {[replayed], "replaying"}

      assert %DateTime{} = record.replay_sent_at
    end
  end

  describe "claim_replays/1, twice" do
    # Two overlapping streams of one consumer (a deploy) never both send it.
    test "claims a replay once" do
      consumer = unique_consumer()
      position = park!(consumer)
      {:ok, _replaying} = ParkedStreamMessages.replay(consumer, position, @janus_admin)
      [_claimed] = ParkedStreamMessages.claim_replays(consumer)

      claimed_again = ParkedStreamMessages.claim_replays(consumer)

      assert claimed_again == []
    end
  end

  describe "give_back_replays/3, after a newer claim" do
    # The record was asked for again and claimed by another stream since:
    # that claim stands.
    test "leaves a replay claimed again since as it is" do
      consumer = unique_consumer()
      position = park!(consumer)
      first_claim = ~U[2026-12-01 18:00:00.000000Z]
      newer_claim = ~U[2026-12-01 18:00:05.000000Z]
      {:ok, _replaying} = ParkedStreamMessages.replay(consumer, position, @janus_admin)
      unsent = ParkedStreamMessages.claim_replays(consumer, first_claim)
      {:ok, _replaying} = ParkedStreamMessages.replay(consumer, position, @janus_admin)
      [_claimed] = ParkedStreamMessages.claim_replays(consumer, newer_claim)

      :ok = ParkedStreamMessages.give_back_replays(consumer, unsent, first_claim)

      assert hd(ParkedStreamMessages.list(consumer: consumer)).replay_sent_at == newer_claim
    end
  end

  describe "report_replay/4" do
    test "closes the record as replayed once the consumer handled the replay" do
      consumer = unique_consumer()
      position = park!(consumer)
      {:ok, _replaying} = ParkedStreamMessages.replay(consumer, position, @janus_admin)
      [_claimed] = ParkedStreamMessages.claim_replays(consumer)

      :ok = ParkedStreamMessages.report_replay(consumer, position, 1, :handled)

      [record] = ParkedStreamMessages.list(consumer: consumer, include_closed: true)
      assert record.status == "replayed"
      assert %DateTime{} = record.closed_at
    end
  end

  describe "report_replay/4, failed" do
    test "puts the record back open with the replay's error once the consumer failed the replay" do
      consumer = unique_consumer()
      position = park!(consumer)
      replay_error = "the replay is not a DomainEvent envelope: unknown_event_type"
      {:ok, _replaying} = ParkedStreamMessages.replay(consumer, position, @janus_admin)
      [_claimed] = ParkedStreamMessages.claim_replays(consumer)

      :ok = ParkedStreamMessages.report_replay(consumer, position, 1, {:failed, replay_error})

      [record] = ParkedStreamMessages.list(consumer: consumer)

      assert {record.status, record.last_replay_error, record.closed_at} ==
               {"open", replay_error, nil}
    end
  end

  describe "report_replay/4, of no replay" do
    # A Janus admin dismissed it while the consumer replayed it, or the
    # consumer reports a position it was never sent as a replay.
    test "refuses the outcome of a parked stream message that is not replaying, leaving it as it is" do
      consumer = unique_consumer()
      position = park!(consumer)

      refusal = ParkedStreamMessages.report_replay(consumer, position, 1, :handled)

      assert {refusal, hd(ParkedStreamMessages.list(consumer: consumer)).status} ==
               {{:error, :not_replaying}, "open"}
    end
  end

  describe "list/1" do
    # What a Janus admin still has to act on.
    test "lists the open parked stream messages of the consumer, not the closed ones, in position order" do
      consumer = unique_consumer()
      first = park!(consumer)
      dismissed = park!(consumer)
      last = park!(consumer)
      {:ok, _dismissed} = ParkedStreamMessages.dismiss(consumer, dismissed, @janus_admin, @reason)

      listed = ParkedStreamMessages.list(consumer: consumer)

      assert Enum.map(listed, &Position.of/1) == [first, last]
    end
  end

  # Parks a stream message recorded in the outbox and returns its position.
  defp park!(consumer) do
    position = Position.of(record!(WireEvent.roster_changed()))
    _parked = ParkedStreamMessages.park(consumer, position, @error, @crashes)
    position
  end

  # Records one domain event in the outbox and returns it as published.
  defp record!(event) do
    {:ok, [published]} =
      Repo.transact(fn -> {:ok, Outbox.append(Server.DomainEventsFixture.versioned([event]))} end)

    published
  end

  # Each test parks under a consumer name of its own, so async tests never
  # wait on each other's rows.
  defp unique_consumer, do: "consumer_#{System.unique_integer([:positive])}"
end
