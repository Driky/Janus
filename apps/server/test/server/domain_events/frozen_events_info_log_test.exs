defmodule Server.DomainEvents.FrozenEventsInfoLogTest do
  # Not async: the tests log warnings and up, and these raise Logger's
  # level to info, which every process shares.
  use Server.DataCase, async: false

  @moduletag :capture_log

  import ExUnit.CaptureLog

  alias Server.DomainEvents.{FrozenEvents, Outbox, Position}
  alias Server.DomainEventsFixture.WireEvent

  @error "The domain event handler Bot.Notify failed on RosterChanged: it returned :error"

  setup do
    previous_level = Logger.level()
    Logger.configure(level: :info)
    on_exit(fn -> Logger.configure(level: previous_level) end)
  end

  test "a retry asked for now logs at info that the next retry is due now, naming the Event and the consumer" do
    consumer = "consumer_#{System.unique_integer([:positive])}"
    gathering_id = Ecto.UUID.generate()
    {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
    now = DateTime.add(frozen.frozen_at, 1, :second)

    expected_line =
      "[info] asked for the next retry of Event #{gathering_id} of consumer #{consumer} " <>
        "now: it is due at #{DateTime.to_iso8601(now)}, so the retry job asks for the " <>
        "replay of its head at its next tick"

    log =
      capture_log([level: :info], fn -> FrozenEvents.retry_now(consumer, gathering_id, now) end)

    assert log =~ expected_line
  end

  # Records one RosterChanged about the Event `gathering_id` in the outbox
  # and returns its position.
  defp record!(gathering_id) do
    event = WireEvent.new("RosterChanged", %{"event_id" => gathering_id})

    {:ok, [published]} =
      Repo.transact(fn -> {:ok, Outbox.append(Server.DomainEventsFixture.versioned([event]))} end)

    Position.of(published)
  end
end
