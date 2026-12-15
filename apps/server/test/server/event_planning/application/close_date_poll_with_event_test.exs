defmodule Server.EventPlanning.Application.CloseDatePollWithEventTest do
  # What a set date and a cancel do to the event's date poll.
  use Server.DataCase, async: true

  import Ecto.Query
  import Server.EventVersionsFixture
  import Server.SnowflakeFixture

  alias Server.DomainEvents.OutboxRow
  alias Server.EventPlanning
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.OpenDatePoll
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoDatePollRepository
  alias Server.EventPlanning.Infrastructure.EctoEventRepository

  @now ~U[2026-12-06 12:00:00Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @an_option_start "2999-06-12T18:00"
  @no_option_start "2999-06-20T18:00"

  # The date set is the organizers', an option's or not: no option is
  # chosen either way. The poll's close comes first, and the bot asks
  # everyone Interested to confirm only for the EventScheduled whose Event
  # version numbers the event's schedule.
  for {label, start} <- [
        {"a date option's", @an_option_start},
        {"no date option's", @no_option_start}
      ] do
    test "closes the open poll of an event whose date is set, the date being #{label}, recording DatePollClosed then EventScheduled" do
      %{event_id: event_id, poll_id: poll_id} = picking!()
      {version_before, _recorded} = versions(event_id)
      closed_version = version_before + 1
      scheduled_version = version_before + 2

      expected_recorded = [
        {"DatePollClosed", closed_version,
         %{"event_id" => event_id, "date_poll_id" => poll_id, "reason" => "set_date"}},
        {"EventScheduled", scheduled_version,
         %{
           "event_id" => event_id,
           "person_id" => @organizer_id,
           "schedule" => %{
             "starts_at" => String.replace(unquote(start), "T18:00", "T16:00:00Z"),
             "time_zone" => "Europe/Paris",
             "duration_minutes" => 180
           }
         }}
      ]

      {:ok, scheduled} = set_date(event_id, unquote(start))

      assert {scheduled.status, scheduled.schedule_event_version, poll_state(event_id),
              recorded_after(event_id, version_before)} ==
               {:scheduled, scheduled_version, {:closed, :set_date, nil}, expected_recorded}
    end
  end

  defp set_date(event_id, start) do
    schedule = %{starts_at_local: start, time_zone: "Europe/Paris", duration_minutes: 180}

    event_id
    |> acting(@organizer_id)
    |> Map.put(:schedule, schedule)
    |> EventPlanning.set_date()
  end

  defp acting(event_id, person_id), do: %{event_id: event_id, acting_person_id: person_id}

  defp poll_state(event_id) do
    {:ok, poll} = EctoDatePollRepository.current(EventId.new!(event_id))
    {poll.status, poll.closed_reason, poll.chosen_option_id}
  end

  # The domain events recorded about the event past `version`, in outbox
  # order, each with its Event version.
  defp recorded_after(event_id, version) do
    Repo.all(
      from row in OutboxRow,
        where:
          fragment("?->>'event_id'", row.payload) == ^event_id and row.event_version > ^version,
        order_by: [row.transaction_id, row.sequence],
        select: {row.type, row.event_version, row.payload}
    )
  end

  # A published call for interest with a poll open on it: its ID, the
  # poll's and its date options'.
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

    event_id = draft.id.value

    {:ok, _published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        acting(event_id, @organizer_id),
        @now
      )

    poll = open!(event_id)
    %{event_id: event_id, poll_id: poll.id.value, options: Enum.map(poll.options, & &1.id.value)}
  end

  defp open!(event_id) do
    stated_poll = %{
      options: [%{starts_at_local: @an_option_start}, %{starts_at_local: "2999-06-13T18:00"}],
      duration_minutes: 180,
      time_zone: "Europe/Paris",
      deadline_at_local: "2999-06-09T18:00",
      bump_every_day: false
    }

    {:ok, poll} =
      OpenDatePoll.run(
        EctoEventRepository,
        EctoDatePollRepository,
        Map.put(acting(event_id, @organizer_id), :poll, stated_poll),
        @now
      )

    poll
  end
end
