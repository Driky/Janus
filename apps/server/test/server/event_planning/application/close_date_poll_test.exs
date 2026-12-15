defmodule Server.EventPlanning.Application.CloseDatePollTest do
  use Server.DataCase, async: true

  import Ecto.Query
  import Server.SnowflakeFixture

  alias Server.DomainEvents.OutboxRow
  alias Server.EventPlanning.Application.CloseDatePoll
  alias Server.EventPlanning.Application.CloseDatePollsAtDeadline
  alias Server.EventPlanning.Application.DatePollView
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.OpenDatePoll
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoDatePollRepository
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.EctoParticipationRepository
  alias Server.EventPlanning.LateDatePollRepository

  @now ~U[2026-12-06 12:00:00Z]
  @after_the_deadline ~U[2027-06-09 16:00:01Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @stated_poll %{
    options: [%{starts_at_local: "2027-06-12T18:00"}, %{starts_at_local: "2027-06-13T18:00"}],
    duration_minutes: 180,
    time_zone: "Europe/Paris",
    deadline_at_local: "2027-06-09T18:00",
    bump_every_day: false
  }

  # The close is decided on the poll as read, and stored only while it is
  # still open: whatever closed it in between closed it, once.
  for {label, competing_write, closed_reason} <- [
        {"its deadline", :deadline, :deadline},
        {"another click of an organizer", :organizer, :organizer}
      ] do
    test "answers a poll that #{label} closed first as it is, recording no second DatePollClosed" do
      event_id = picking!()
      competing_write = unquote(competing_write)
      LateDatePollRepository.compete_before_close(fn -> compete(competing_write, event_id) end)

      {:ok, %DatePollView{poll: poll}} = close(LateDatePollRepository, event_id)

      assert {poll.status, poll.closed_reason, closes_recorded()} ==
               {:closed, unquote(closed_reason), [unquote(Atom.to_string(closed_reason))]}
    end
  end

  # What moved the event on ended the vote: the organizer's close is not
  # recorded on an event that no longer picks a date.
  for competing_write <- [:set_date, :cancel] do
    test "records no DatePollClosed of the organizer once a #{competing_write} moved the event on first" do
      event_id = picking!()
      competing_write = unquote(competing_write)
      LateDatePollRepository.compete_before_close(fn -> compete(competing_write, event_id) end)

      assert {:ok, %DatePollView{}} = close(LateDatePollRepository, event_id)
      refute "organizer" in closes_recorded()
    end
  end

  # The close was for the poll the organizer saw: one opened since, once
  # that one closed, is not closed with it, a poll closing for good, nor
  # answered as though it were theirs.
  test "refuses a poll that another one replaced first, leaving the new one open" do
    event_id = picking!()

    LateDatePollRepository.compete_before_close(fn ->
      compete(:deadline, event_id)
      open!(event_id)
    end)

    refused = close(LateDatePollRepository, event_id)
    {:ok, current} = EctoDatePollRepository.current(EventId.new!(event_id))

    assert {refused, current.status, closes_recorded()} ==
             {{:error, :poll_changed}, :open, ["deadline"]}
  end

  defp compete(:deadline, _event_id),
    do:
      %{closed: 1} =
        CloseDatePollsAtDeadline.run(
          EctoEventRepository,
          EctoDatePollRepository,
          EctoParticipationRepository,
          @after_the_deadline,
          100
        )

  defp compete(:organizer, event_id),
    do: {:ok, _view} = close(EctoDatePollRepository, event_id)

  defp compete(:cancel, event_id),
    do: {:ok, _event} = Server.EventPlanning.cancel_event(input(event_id))

  defp compete(:set_date, event_id) do
    schedule = %{
      starts_at_local: "2999-06-12T18:00",
      time_zone: "Europe/Paris",
      duration_minutes: 180
    }

    {:ok, _event} =
      Server.EventPlanning.set_date(Map.put(input(event_id), :schedule, schedule))
  end

  # Closes the poll the organizer sees: the event's current one, as read
  # before any competing write.
  defp close(polls, event_id) do
    {:ok, poll} = EctoDatePollRepository.current(EventId.new!(event_id))
    input = Map.put(input(event_id), :date_poll_id, poll.id.value)

    CloseDatePoll.run(EctoEventRepository, polls, EctoParticipationRepository, input)
  end

  defp input(event_id), do: %{event_id: event_id, acting_person_id: @organizer_id}

  # The reasons of the DatePollClosed recorded, oldest first.
  defp closes_recorded,
    do:
      Repo.all(
        from row in OutboxRow,
          where: row.type == "DatePollClosed",
          order_by: [row.transaction_id, row.sequence],
          select: fragment("?->>'reason'", row.payload)
      )

  # A published call for interest with a poll open on it.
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

    {:ok, _published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        input(draft.id.value),
        @now
      )

    open!(draft.id.value)
    draft.id.value
  end

  defp open!(event_id) do
    {:ok, _poll} =
      OpenDatePoll.run(
        EctoEventRepository,
        EctoDatePollRepository,
        Map.put(input(event_id), :poll, @stated_poll),
        @now
      )
  end
end
