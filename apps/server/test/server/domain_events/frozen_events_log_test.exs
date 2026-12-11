defmodule Server.DomainEvents.FrozenEventsLogTest do
  # Runs apart from the async tests (async: false): it logs at info, for
  # every process, and the log is captured from every process.
  use Server.DataCase, async: false

  # The setup of a test logs too: only what a test captures is checked.
  @moduletag :capture_log

  import ExUnit.CaptureLog

  alias Server.DomainEvents.{FrozenEvents, Outbox, Position, VersionedDomainEvent}
  alias Server.DomainEventsFixture.WireEvent

  describe "hold/3, in the log" do
    setup :log_at_info

    # Expected whenever two commands on one Event raced: info, not a
    # warning, and it names what the Event waits for.
    test "logs at info a freeze for order, naming the Event, the Event version held and the one awaited" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      early = record_version!(gathering_id, 3)
      _awaited = record_version!(gathering_id, 2)
      token = Position.to_string(early)

      expected_line =
        "[info] froze Event #{gathering_id} for order for consumer #{consumer}: the stream " <>
          "message at position #{token} carries Event version 3, read before Event version 2, " <>
          "which comes later in the stream. The consumer holds back the Event's stream " <>
          "messages until the lower versions are dealt with"

      log =
        capture_log([level: :info], fn ->
          {:ok, :held} = FrozenEvents.hold(consumer, early, gathering_id)
        end)

      assert log =~ expected_line
    end
  end

  defp log_at_info(_context) do
    previous_level = Logger.level()
    Logger.configure(level: :info)
    on_exit(fn -> Logger.configure(level: previous_level) end)
  end

  # Records one RosterChanged about the Event `gathering_id` with the Event
  # version `event_version` and returns its position.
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
