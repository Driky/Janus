defmodule Server.DomainEvents.FrozenEventRetriesTest do
  # Runs apart from the async tests (async: false), in shared sandbox mode,
  # so the process reads and writes through the test's own transaction, and
  # retries no other test's frozen Events.
  use Server.DataCase, async: false

  # Freezing logs a warning, which these tests do not check.
  @moduletag :capture_log

  alias Server.DomainEvents.{
    Feed,
    FrozenEventRetries,
    FrozenEventRow,
    FrozenEvents,
    Outbox,
    ParkedStreamMessageRow,
    Position
  }

  alias Server.DomainEventsFixture.WireEvent

  @error "The domain event handler Bot.Notify failed on RosterChanged: it returned :error"
  @wait 2_000

  describe "the retry job" do
    # It wakes the streams once it asked for a replay, so the test waits
    # for that rather than a fixed time.
    test "asks for the replay of a frozen Event's head once its retry is due, waking the streams" do
      consumer = "consumer_#{System.unique_integer([:positive])}"
      gathering_id = Ecto.UUID.generate()
      {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
      :ok = make_due!(frozen)
      :ok = Feed.subscribe()

      start_supervised!({FrozenEventRetries, interval: 10})

      assert_receive {Feed, :appended}, @wait
      assert Repo.get_by!(ParkedStreamMessageRow, consumer: consumer).status == "replaying"
    end
  end

  # Moves the frozen Event's next retry into the past.
  defp make_due!(frozen) do
    past = DateTime.add(DateTime.utc_now(), -1, :second)

    {1, _rows} =
      Repo.update_all(where(FrozenEventRow, id: ^frozen.id), set: [next_retry_at: past])

    :ok
  end

  defp record!(gathering_id) do
    event = WireEvent.new("RosterChanged", %{"event_id" => gathering_id})
    {:ok, [published]} = Repo.transact(fn -> {:ok, Outbox.append([event])} end)
    Position.of(published)
  end
end
