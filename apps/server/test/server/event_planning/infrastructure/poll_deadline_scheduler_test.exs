defmodule Server.EventPlanning.Infrastructure.PollDeadlineSchedulerTest do
  # Runs apart from the async tests (async: false): the scheduler's process
  # reads and writes through the test's own transaction, in shared sandbox
  # mode, and the log handler that forwards lines is global.
  use Server.DataCase, async: false

  import ExUnit.CaptureLog
  import Server.SnowflakeFixture

  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.OpenDatePoll
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.FailingDatePollRepository
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoDatePollRepository
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.PollDeadlineScheduler
  alias Server.Test.LogForwarder

  # Long gone when a test runs, as is the deadline of the polls opened
  # then, so the process, which closes at the current instant, finds them
  # due.
  @now ~U[2026-11-01 12:00:00Z]
  @deadline_at_local "2026-11-10T18:00"
  # A second after the deadline, 18:00 in Paris, in winter.
  @after_the_deadline ~U[2026-11-10 17:00:01Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @batch_size 100
  @closed_event [:server, :event_planning, :poll_deadline, :closed]

  describe "close/1" do
    test "emits a telemetry event with how many polls it closed" do
      telemetry_ref = :telemetry_test.attach_event_handlers(self(), [@closed_event])
      on_exit(fn -> :telemetry.detach(telemetry_ref) end)
      _event_ids = [picking!(), picking!()]

      _outcome = close()

      assert_received {@closed_event, ^telemetry_ref, %{count: 2}, _metadata}
    end

    test "logs at info how many polls it closed, and at what instant" do
      log_at_info!()
      _event_ids = [picking!(), picking!()]

      expected_line =
        "[info] closed 2 date polls at their deadline, it having passed at " <>
          DateTime.to_iso8601(@after_the_deadline)

      log = capture_log([level: :info], fn -> close() end)

      assert log =~ expected_line
    end

    # The job runs every minute: a line for every run that found nothing
    # to close would bury the ones that say something.
    test "logs nothing at info when no poll is due" do
      log_at_info!()

      log = capture_log([level: :info], fn -> close() end)

      refute log =~ "date poll"
    end

    test "logs an error naming the event of each poll it could not close, and closes the others" do
      failing = picking!()
      _other = picking!()
      :ok = FailingDatePollRepository.fail_closing(failing)

      expected_line =
        "[error] closing the date poll of event #{failing} at its deadline failed; the next " <>
          "run tries it again:"

      log =
        capture_log(fn ->
          assert %{closed: 1} = close(polls: FailingDatePollRepository)
        end)

      assert log =~ expected_line
    end

    # Every poll after it would fail the same way, so the run stops there,
    # with one warning, and the next run tries them all again.
    test "stops a run at the first poll it could not close because the database is away, warning once" do
      failing = picking!()
      left_open = picking!()
      lost = %DBConnection.ConnectionError{message: "the connection to Postgres was lost"}
      :ok = FailingDatePollRepository.fail_closing(failing, fn -> raise lost end)

      expected_line =
        "[warning] closing the date poll of event #{failing} at its deadline could not run, " <>
          "the database is away; the run stops there, and the next one tries again:"

      log = capture_log(fn -> close(polls: FailingDatePollRepository) end)

      warnings = Regex.scan(~r/\[warning\] closing .* could not run, the database is away/, log)

      assert {length(warnings), log =~ expected_line, poll_status(left_open)} == {1, true, :open}
    end

    # Postgres goes away after the first batch committed: the poll closed
    # before is stored, so it is counted all the same.
    test "counts the polls a run closed before a read failed, and warns about the read" do
      telemetry_ref = :telemetry_test.attach_event_handlers(self(), [@closed_event])
      on_exit(fn -> :telemetry.detach(telemetry_ref) end)
      batch_size = 1
      reads_before = 1
      lost = %DBConnection.ConnectionError{message: "the connection to Postgres was lost"}
      _event_ids = [picking!(), picking!()]
      :ok = FailingDatePollRepository.fail_reading(reads_before, fn -> raise lost end)

      expected_line =
        "[warning] closing date polls at their deadline could not run, the database is away; " <>
          "the next run tries again:"

      log =
        capture_log(fn -> close(batch_size: batch_size, polls: FailingDatePollRepository) end)

      assert_received {@closed_event, ^telemetry_ref, %{count: 1}, _metadata}
      assert log =~ expected_line
    end
  end

  describe "the scheduler's process" do
    # The polls' deadline passed while no server ran: the first run closes
    # the one it finds, and a later run the next.
    test "closes a poll whose deadline passed while the server was down at its first run, then runs again at every interval" do
      telemetry_ref = :telemetry_test.attach_event_handlers(self(), [@closed_event])
      on_exit(fn -> :telemetry.detach(telemetry_ref) end)
      wait = 2_000
      _first = picking!()

      start_supervised!(
        {PollDeadlineScheduler, interval: 50, first_run: 0, batch_size: @batch_size}
      )

      assert_receive {@closed_event, ^telemetry_ref, %{count: 1}, _metadata}, wait
      _second = picking!()
      assert_receive {@closed_event, ^telemetry_ref, %{count: 1}, _metadata}, wait
    end

    # A failure the database will give again, such as a missing table or
    # grant, is no reason to restart the process: it logs it at each run.
    # Two failures logged by the process first started show it outlived
    # the first.
    @tag :takes_a_table_away
    test "logs an error when a run fails otherwise, and keeps running" do
      :ok = LogForwarder.forward_to_self()
      wait = 2_000
      interval = 10
      expected_line = "closing date polls at their deadline failed; the next run tries again:"
      _renamed = Repo.query!("ALTER TABLE event_planning.date_polls RENAME TO date_polls_gone")

      log =
        capture_log(fn ->
          scheduler =
            start_supervised!(
              {PollDeadlineScheduler, interval: interval, first_run: 0, batch_size: @batch_size}
            )

          assert_receive {:log, :error, ^expected_line <> _first_cause, ^scheduler}, wait
          assert_receive {:log, :error, ^expected_line <> _second_cause, ^scheduler}, wait
        end)

      refute log =~ "terminating"
    end
  end

  describe "configuration" do
    # A poll is closed within a minute of its deadline, and soon after a
    # start, so one whose deadline passed while the server was down is
    # closed once it is back. The tests turn the process off and call
    # close/1 themselves.
    test "runs every minute, first 10 seconds after the start, 100 polls a read, and is off in the tests" do
      expected = [batch_size: 100, enabled: false, first_run: 10_000, interval: 60_000]

      options = Application.fetch_env!(:janus_server, PollDeadlineScheduler)

      assert Enum.sort(options) == expected
    end
  end

  defp close(options \\ []) do
    [now: @after_the_deadline, batch_size: @batch_size]
    |> Keyword.merge(options)
    |> PollDeadlineScheduler.close()
  end

  defp log_at_info! do
    previous_level = Logger.level()
    Logger.configure(level: :info)
    on_exit(fn -> Logger.configure(level: previous_level) end)
  end

  defp poll_status(event_id) do
    {:ok, poll} = EctoDatePollRepository.current(EventId.new!(event_id))
    poll.status
  end

  # The ID of a published call for interest with a poll open on it until
  # the deadline.
  defp picking! do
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
          mode: "call_for_interest",
          schedule: nil
        },
        @now
      )

    acting = %{event_id: draft.id.value, acting_person_id: @organizer_id}

    {:ok, _published} =
      PublishEvent.run(EctoEventRepository, ForumChannelsStubs.WithForum, acting, @now)

    stated_poll = %{
      options: [%{starts_at_local: "2026-11-14T18:00"}, %{starts_at_local: "2026-11-15T18:00"}],
      duration_minutes: 180,
      time_zone: "Europe/Paris",
      deadline_at_local: @deadline_at_local,
      bump_every_day: false
    }

    {:ok, _poll} =
      OpenDatePoll.run(
        EctoEventRepository,
        EctoDatePollRepository,
        Map.put(acting, :poll, stated_poll),
        @now
      )

    draft.id.value
  end
end
