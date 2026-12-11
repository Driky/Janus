defmodule Server.EventPlanning.Infrastructure.TookPlaceSchedulerTest do
  # Runs apart from the async tests (async: false): the scheduler's process
  # reads and writes through the test's own transaction, in shared sandbox
  # mode, and the log handler that forwards lines is global.
  use Server.DataCase, async: false

  import ExUnit.CaptureLog
  import Server.SnowflakeFixture

  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.TookPlaceScheduler

  @now ~U[2026-12-06 12:00:00Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @batch_size 100
  @marked_event [:server, :event_planning, :took_place, :marked]
  # 18:00 in Paris, for 180 minutes: the events end at 19:00 UTC.
  @after_their_end ~U[2027-06-12 19:00:01Z]

  describe "mark/1" do
    test "emits a telemetry event with how many events it marked" do
      telemetry_ref = :telemetry_test.attach_event_handlers(self(), [@marked_event])
      on_exit(fn -> :telemetry.detach(telemetry_ref) end)
      _events = [publish!(), publish!()]

      _outcome = TookPlaceScheduler.mark(now: @after_their_end, batch_size: @batch_size)

      assert_received {@marked_event, ^telemetry_ref, %{count: 2}, _metadata}
    end

    test "logs at info how many events it marked, and at what instant" do
      previous_level = Logger.level()
      Logger.configure(level: :info)
      on_exit(fn -> Logger.configure(level: previous_level) end)
      _events = [publish!(), publish!()]

      expected_line =
        "[info] marked 2 scheduled events as took place, their end having passed at " <>
          DateTime.to_iso8601(@after_their_end)

      log =
        capture_log([level: :info], fn ->
          TookPlaceScheduler.mark(now: @after_their_end, batch_size: @batch_size)
        end)

      assert log =~ expected_line
    end

    # The scheduler runs every minute: a line for every run that found
    # nothing to mark would bury the ones that say something.
    test "logs nothing at info when no event ended" do
      previous_level = Logger.level()
      Logger.configure(level: :info)
      on_exit(fn -> Logger.configure(level: previous_level) end)

      log =
        capture_log([level: :info], fn ->
          TookPlaceScheduler.mark(now: @after_their_end, batch_size: @batch_size)
        end)

      refute log =~ "as took place"
    end
  end

  defp publish! do
    {:ok, draft, :drafted} =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{
          acting_person_id: @organizer_id,
          idempotency_key: "discord-interaction:" <> unique_snowflake(),
          discord_server_id: "1100000000000000001",
          title: "Picnic by the lake",
          description: "Bring something to share.",
          mode: "fixed_date",
          schedule: %{
            starts_at_local: "2027-06-12T18:00",
            time_zone: "Europe/Paris",
            duration_minutes: 180
          }
        },
        @now
      )

    {:ok, published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{event_id: draft.id.value, acting_person_id: @organizer_id},
        @now
      )

    published
  end
end
