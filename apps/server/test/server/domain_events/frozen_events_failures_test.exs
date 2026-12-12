defmodule Server.DomainEvents.FrozenEventsFailuresTest do
  # Runs apart from the async tests (async: false): each test makes a
  # write fail from a trigger it creates in its transaction, which rolls
  # back with it, and that DDL would hold up every async test writing the
  # same table meanwhile.
  use Server.DataCase, async: false

  # Freezing and the failures log, which these tests do not check.
  @moduletag :capture_log

  alias Server.DomainEvents.{FrozenEventRow, FrozenEvents, Outbox, Position}
  alias Server.DomainEventsFixture.WireEvent

  @error "The domain event handler Bot.Notify failed on RosterChanged: it returned :error"

  describe "retry_due/2, alerting the Janus admin" do
    # Each alert commits on its own: one already committed is announced
    # before the next alert's transaction, so the database away for a
    # moment during it never loses the first, which no later run finds
    # due again.
    test "announces an alert it committed though a later alert of the same run fails" do
      telemetry_ref = attach_alerts()
      consumer = unique_consumer()
      first_id = Ecto.UUID.generate()
      second_id = Ecto.UUID.generate()
      {:ok, first} = FrozenEvents.freeze(consumer, record!(first_id), first_id, @error)
      {:ok, second} = FrozenEvents.freeze(consumer, record!(second_id), second_id, @error)
      alert_at = DateTime.add(second.critical_failure_at, alert_after(), :millisecond)
      :ok = fail_alert!(second, "connection_failure")

      assert_raise Postgrex.Error, fn -> FrozenEvents.retry_due(alert_at) end

      assert Enum.map(alerts(telemetry_ref, consumer), fn {_measurements, metadata} ->
               metadata.event_id
             end) == [first.event_id]
    end
  end

  defp alert_after,
    do: Application.fetch_env!(:janus_server, FrozenEvents)[:alert_after]

  # Makes the write that marks `frozen` alerted raise the Postgres error
  # `error_code` (a condition name, such as connection_failure), from a
  # trigger created in the test's transaction, which rolls back with it.
  defp fail_alert!(%FrozenEventRow{id: id}, error_code) do
    _created =
      Repo.query!("""
      CREATE FUNCTION domain_events.fail_alert() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
        RAISE EXCEPTION 'the alert of the frozen Event failed' USING ERRCODE = '#{error_code}';
      END
      $$
      """)

    _created =
      Repo.query!(
        "CREATE TRIGGER fail_alert BEFORE UPDATE ON domain_events.frozen_events " <>
          "FOR EACH ROW WHEN (OLD.id = #{id} AND NEW.alerted_at IS NOT NULL) " <>
          "EXECUTE FUNCTION domain_events.fail_alert()"
      )

    :ok
  end

  # Collects the alert telemetry events from here on, for alerts/2.
  defp attach_alerts do
    alert_event = [:server, :domain_events, :frozen_event, :alert]
    telemetry_ref = :telemetry_test.attach_event_handlers(self(), [alert_event])
    on_exit(fn -> :telemetry.detach(telemetry_ref) end)
    telemetry_ref
  end

  # The alerts received for `consumer` so far, each its measurements and
  # metadata, in the order they came.
  defp alerts(telemetry_ref, consumer, received \\ []) do
    receive do
      {[:server, :domain_events, :frozen_event, :alert], ^telemetry_ref, measurements,
       %{consumer: ^consumer} = metadata} ->
        alerts(telemetry_ref, consumer, [{measurements, metadata} | received])
    after
      0 -> Enum.reverse(received)
    end
  end

  defp record!(gathering_id) do
    event = WireEvent.new("RosterChanged", %{"event_id" => gathering_id})

    {:ok, [published]} =
      Repo.transact(fn -> {:ok, Outbox.append(Server.DomainEventsFixture.versioned([event]))} end)

    Position.of(published)
  end

  defp unique_consumer, do: "consumer_#{System.unique_integer([:positive])}"
end
