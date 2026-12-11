defmodule Server.DomainEvents.ParkedStreamMessagesLogTest do
  # Runs apart from the async tests (async: false): it logs at info, for
  # every process, and the log is captured from every process.
  use Server.DataCase, async: false

  # The setup of a test logs too: only what a test captures is checked.
  @moduletag :capture_log

  import ExUnit.CaptureLog

  alias Server.DomainEvents.{
    FrozenEvents,
    Outbox,
    ParkedStreamMessages,
    Position,
    VersionedDomainEvent
  }

  alias Server.DomainEventsFixture.WireEvent

  @error "** (RuntimeError) the stream could not get past it"
  @crashes 3
  @janus_admin "ada"
  @reason "the decode bug is fixed in the next release, and the roster is right already"

  describe "dismiss/4, in the log" do
    setup :log_at_info

    test "logs at info who dismissed which parked stream message, and why" do
      consumer = unique_consumer()
      position = park!(consumer)
      token = Position.to_string(position)

      expected_line =
        "[info] Janus admin #{@janus_admin} dismissed the parked stream message at position " <>
          "#{token} of consumer #{consumer}: #{@reason}"

      log =
        capture_log([level: :info], fn ->
          {:ok, _dismissed} =
            ParkedStreamMessages.dismiss(consumer, position, @janus_admin, @reason)
        end)

      assert log =~ expected_line
    end

    test "logs a refused dismissal, with who asked and why it was refused" do
      consumer = unique_consumer()
      position = %Position{transaction_id: 742, sequence: 18}

      expected_line =
        "[warning] refused Janus admin #{@janus_admin}'s dismissal of the stream message at " <>
          "position 742-18 of consumer #{consumer}: no stream message of that consumer is " <>
          "parked there"

      log =
        capture_log([level: :info], fn ->
          {:error, :not_parked} =
            ParkedStreamMessages.dismiss(consumer, position, @janus_admin, @reason)
        end)

      assert log =~ expected_line
    end
  end

  describe "replay/4, in the log" do
    setup :log_at_info

    test "logs at info who asked for the replay of which parked stream message" do
      consumer = unique_consumer()
      position = park!(consumer)
      token = Position.to_string(position)

      expected_line =
        "[info] Janus admin #{@janus_admin} asked for replay 1 of the parked stream message " <>
          "at position #{token} of consumer #{consumer}"

      log =
        capture_log([level: :info], fn ->
          {:ok, _replaying} = ParkedStreamMessages.replay(consumer, position, @janus_admin)
        end)

      assert log =~ expected_line
    end
  end

  describe "replay/4, again while one is sent, in the log" do
    # The consumer may still be handling the replay sent before.
    test "warns that the replay sent before has no outcome yet, so the consumer may handle it twice" do
      consumer = unique_consumer()
      position = park!(consumer)
      {:ok, _replaying} = ParkedStreamMessages.replay(consumer, position, @janus_admin)
      [_claimed] = ParkedStreamMessages.claim_replays(consumer)
      [sent] = ParkedStreamMessages.list(consumer: consumer)

      expected_line =
        "[warning] Janus admin #{@janus_admin} asked again for the replay of the parked " <>
          "stream message at position #{Position.to_string(position)} of consumer " <>
          "#{consumer}, whose previous replay was sent at " <>
          "#{DateTime.to_iso8601(sent.replay_sent_at)} and has no outcome yet: the consumer " <>
          "may handle the stream message twice"

      log =
        capture_log(fn ->
          {:ok, _replaying} = ParkedStreamMessages.replay(consumer, position, @janus_admin)
        end)

      assert log =~ expected_line
    end
  end

  describe "give_back_replays/3, in the log" do
    setup :log_at_info

    # Words that fit both kinds of consumer: the bot's stream gives them
    # back once its client went, a consumer that runs in the server once
    # it stopped before handing them on.
    test "logs at info which claimed replays go back unsent, to be handed on again" do
      consumer = unique_consumer()
      position = park!(consumer)
      claimed_at = DateTime.utc_now()
      {:ok, _replaying} = ParkedStreamMessages.replay(consumer, position, @janus_admin)
      unsent = ParkedStreamMessages.claim_replays(consumer, claimed_at)

      expected_line =
        "[info] consumer #{consumer} claimed the replays at positions " <>
          "#{Position.to_string(position)} and could not hand them on: they are given back, " <>
          "and handed on again the next time the consumer reads"

      log =
        capture_log([level: :info], fn ->
          :ok = ParkedStreamMessages.give_back_replays(consumer, unsent, claimed_at)
        end)

      assert log =~ expected_line
    end
  end

  describe "reopen_unsendable_replay/3, after a newer request, in the log" do
    # A Janus admin asked again between the stream's claim and its reopening:
    # the record is not the stream's to open, and the log must not say it is.
    test "says the record was left as it is, not that it is open again" do
      consumer = unique_consumer()
      position = park!(consumer)
      claimed_at = DateTime.utc_now()
      {:ok, _replaying} = ParkedStreamMessages.replay(consumer, position, @janus_admin)
      [claimed] = ParkedStreamMessages.claim_replays(consumer, claimed_at)
      {:ok, _replaying} = ParkedStreamMessages.replay(consumer, position, @janus_admin)
      wrong_line = "It is open again"

      expected_line =
        "it was asked for again or parked again since that stream claimed it, so it is left " <>
          "as it is"

      log =
        capture_log(fn ->
          :ok = ParkedStreamMessages.reopen_unsendable_replay(consumer, claimed, claimed_at)
        end)

      refute log =~ wrong_line
      assert log =~ expected_line
    end
  end

  describe "replay/4, refused, in the log" do
    test "logs a refused replay, with who asked and why it was refused" do
      consumer = unique_consumer()
      position = park!(consumer)
      {:ok, _dismissed} = ParkedStreamMessages.dismiss(consumer, position, @janus_admin, @reason)

      expected_line =
        "[warning] refused Janus admin #{@janus_admin}'s replay of the stream message at " <>
          "position #{Position.to_string(position)} of consumer #{consumer}: it is closed " <>
          "already, dismissed"

      log =
        capture_log(fn ->
          {:error, {:closed, "dismissed"}} =
            ParkedStreamMessages.replay(consumer, position, @janus_admin)
        end)

      assert log =~ expected_line
    end
  end

  describe "replay/4, of a head not ready yet, in the log" do
    test "logs the refused replay, with who asked and the Event version awaited" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      early = record_version!(gathering_id, 2)
      _awaited = record_version!(gathering_id, 1)
      {:ok, :held} = FrozenEvents.hold(consumer, early, gathering_id)

      expected_line =
        "[warning] refused Janus admin #{@janus_admin}'s replay of the stream message at " <>
          "position #{Position.to_string(early)} of consumer #{consumer}: its Event waits for " <>
          "its Event version 1"

      log =
        capture_log(fn ->
          {:error, {:not_ready, 1}} = ParkedStreamMessages.replay(consumer, early, @janus_admin)
        end)

      assert log =~ expected_line
    end
  end

  describe "report_replay/4, in the log" do
    test "warns that a replay failed, with its error and what a Janus admin can do" do
      consumer = unique_consumer()
      position = park!(consumer)
      token = Position.to_string(position)
      replay_error = "the replay is not a DomainEvent envelope: unknown_event_type"
      {:ok, _replaying} = ParkedStreamMessages.replay(consumer, position, @janus_admin)

      expected_line =
        "[warning] consumer #{consumer} failed the replay of the parked stream message at " <>
          "position #{token}: #{replay_error}. It is open again: replay it again or dismiss it"

      log =
        capture_log(fn ->
          :ok = ParkedStreamMessages.report_replay(consumer, position, 1, {:failed, replay_error})
        end)

      assert log =~ expected_line
    end
  end

  describe "report_replay/4, handled, in the log" do
    setup :log_at_info

    test "logs at info that a replay was handled and the parked stream message is closed" do
      consumer = unique_consumer()
      position = park!(consumer)
      {:ok, _replaying} = ParkedStreamMessages.replay(consumer, position, @janus_admin)

      expected_line =
        "[info] consumer #{consumer} handled the replay of the parked stream message at " <>
          "position #{Position.to_string(position)}, which is closed as replayed"

      log =
        capture_log([level: :info], fn ->
          :ok = ParkedStreamMessages.report_replay(consumer, position, 1, :handled)
        end)

      assert log =~ expected_line
    end
  end

  describe "list/1, in the log" do
    setup :log_at_info

    test "logs at info how many parked stream messages it listed, and of which consumer" do
      consumer = unique_consumer()
      _first = park!(consumer)
      _second = park!(consumer)

      expected_line =
        "[info] listed 2 parked stream messages of consumer #{consumer}, open or replaying"

      log = capture_log([level: :info], fn -> ParkedStreamMessages.list(consumer: consumer) end)

      assert log =~ expected_line
    end
  end

  describe "report_replay/4, of an earlier replay, in the log" do
    setup :log_at_info

    # A Janus admin asked again while the first replay was in flight.
    test "logs at info that the outcome of an earlier replay was refused, changing nothing" do
      consumer = unique_consumer()
      position = park!(consumer)
      {:ok, _replaying} = ParkedStreamMessages.replay(consumer, position, @janus_admin)
      {:ok, _replaying} = ParkedStreamMessages.replay(consumer, position, @janus_admin)

      expected_line =
        "[info] refused the outcome of replay 1 of the parked stream message at position " <>
          "#{Position.to_string(position)} of consumer #{consumer}: a Janus admin asked for " <>
          "replay 2 since, which is still replaying, so nothing changed"

      log =
        capture_log([level: :info], fn ->
          {:error, :stale_replay} =
            ParkedStreamMessages.report_replay(consumer, position, 1, :handled)
        end)

      assert log =~ expected_line
    end
  end

  defp log_at_info(_context) do
    previous_level = Logger.level()
    Logger.configure(level: :info)
    on_exit(fn -> Logger.configure(level: previous_level) end)
  end

  defp park!(consumer) do
    {:ok, [published]} =
      Repo.transact(fn ->
        {:ok, Outbox.append(Server.DomainEventsFixture.versioned([WireEvent.roster_changed()]))}
      end)

    position = Position.of(published)
    _parked = ParkedStreamMessages.park(consumer, position, @error, @crashes)
    position
  end

  # Records one RosterChanged about the Event `gathering_id` with the Event
  # version `event_version`, whatever versions its outbox holds, and returns
  # its position: the outbox's order then differs from the versions'.
  defp record_version!(gathering_id, event_version) do
    event =
      VersionedDomainEvent.new(
        WireEvent.new("RosterChanged", %{"event_id" => gathering_id}),
        event_version
      )

    {:ok, [published]} = Repo.transact(fn -> {:ok, Outbox.append([event])} end)
    Position.of(published)
  end

  defp unique_consumer, do: "consumer_#{System.unique_integer([:positive])}"
end
