defmodule Server.EventPlanning.Application.RescheduleEventTest do
  use Server.DataCase, async: true

  import Ecto.Query
  import Server.SnowflakeFixture

  alias Server.DomainEvents.OutboxRow
  alias Server.EventPlanning.Application.CancelEvent
  alias Server.EventPlanning.Application.ConfirmAttendance
  alias Server.EventPlanning.Application.DeclareInterest
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.MarkEventsTookPlace
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.Application.RescheduleEvent
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoDatePollRepository
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.EctoParticipationRepository
  alias Server.EventPlanning.LateEventRepository

  @now ~U[2026-12-06 12:00:00Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @going_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a6a"
  @interested_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a6b"
  @discord_server_id "1100000000000000001"
  # 19:30 in Lisbon on July 3, 2027, is 18:30 UTC (summer time).
  @stated_schedule %{
    starts_at_local: "2027-07-03T19:30",
    time_zone: "Europe/Lisbon",
    duration_minutes: 240
  }
  @starts_at ~U[2027-07-03 18:30:00Z]
  # The date the event is drafted with: 18:00 in Paris on June 12, 2027,
  # 16:00 UTC, for 180 minutes.
  @drafted_stated_schedule %{
    starts_at_local: "2027-06-12T18:00",
    time_zone: "Europe/Paris",
    duration_minutes: 180
  }
  @drafted_schedule %{
    "starts_at" => "2027-06-12T16:00:00Z",
    "time_zone" => "Europe/Paris",
    "duration_minutes" => 180
  }

  # The new date, those it turns back to Interested and its domain events
  # commit together, so the bot draws the post with the new date and asks
  # everyone Interested, those who had confirmed included, to confirm
  # again.
  test "reschedules a scheduled event for its organizer, turning those Going Interested and recording EventRescheduled, then RosterChanged" do
    event = scheduled!()
    event_id = event.id.value
    interested!(event_id, [@going_id, @interested_id])
    going!(event_id, [@going_id])

    expected_recorded = [
      {"EventRescheduled",
       %{
         "event_id" => event_id,
         "person_id" => @organizer_id,
         "schedule" => %{
           "starts_at" => "2027-07-03T18:30:00Z",
           "time_zone" => "Europe/Lisbon",
           "duration_minutes" => 240
         },
         "previous_schedule" => @drafted_schedule,
         "going_cleared_person_ids" => [@going_id]
       }},
      {"RosterChanged", %{"event_id" => event_id}}
    ]

    {:ok, rescheduled} = reschedule(event_id, @organizer_id, @stated_schedule)

    assert {rescheduled.schedule.starts_at, starts_at(event), roster(event),
            last_recorded(event_id, 2)} ==
             {@starts_at, @starts_at, [{@going_id, :interested}, {@interested_id, :interested}],
              expected_recorded}
  end

  # A draft is private to its organizers: telling it apart from a missing
  # event would reveal it, as for setting the date.
  test "finds no event for a Person who does not organize the draft, and reschedules nothing" do
    draft = draft!("fixed_date")
    other_person_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"

    result = reschedule(draft.id.value, other_person_id, @stated_schedule)

    assert {result, recorded("EventRescheduled")} == {{:error, :not_found}, []}
  end

  # The API spec takes any UUID, and EventIds are UUIDv7s only.
  for {label, event_id} <- [
        {"no event has", "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"},
        {"is a UUID of another version, which no event has",
         "0193a3b4-7c1e-4d2f-8a9b-0c1d2e3f4a5c"}
      ] do
    test "finds no event to reschedule under an ID #{label}" do
      assert reschedule(unquote(event_id), @organizer_id, @stated_schedule) ==
               {:error, :not_found}
    end
  end

  # Every reader sees a published event, but only its organizers move its
  # date, whatever their role in its Discord server.
  test "refuses to reschedule a published event for a Person who does not organize it, recording nothing" do
    event = scheduled!()
    other_person_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"

    result = reschedule(event.id.value, other_person_id, @stated_schedule)

    assert {result, starts_at(event), recorded("EventRescheduled")} ==
             {{:error, :not_an_organizer}, ~U[2027-06-12 16:00:00Z], []}
  end

  # Only a scheduled event has a date to move: its organizer's draft gets
  # its date by being drafted with it, a call for interest by Set date,
  # and a cancelled event is off.
  for {label, kind, refusal} <- [
        {"its organizer's draft", :draft, :not_published},
        {"a call for interest gauging interest", :gauging_interest, :not_scheduled},
        {"a cancelled event", :cancelled, :already_cancelled}
      ] do
    test "refuses to reschedule #{label}, recording nothing" do
      event = event!(unquote(kind))

      result = reschedule(event.id.value, @organizer_id, @stated_schedule)

      assert {result, recorded("EventRescheduled")} == {{:error, unquote(refusal)}, []}
    end
  end

  # The schedule follows the rules of a draft's, field by field, named as
  # the request names them: checked first, whatever the event, but for a
  # start in the past, checked once the date moves.
  for {label, schedule, field_path} <- [
        {"a start before the current instant",
         %{starts_at_local: "2026-12-06T11:00", time_zone: "Etc/UTC", duration_minutes: 60},
         [:schedule, :starts_at_local]},
        {"a time zone the server does not know",
         %{starts_at_local: "2027-07-03T19:30", time_zone: "Mars/Olympus", duration_minutes: 60},
         [:schedule, :time_zone]}
      ] do
    test "refuses #{label}, naming the field, and reschedules nothing" do
      event = scheduled!()

      {:error, {:invalid, field_path, _message}} =
        reschedule(event.id.value, @organizer_id, unquote(Macro.escape(schedule)))

      assert {field_path, recorded("EventRescheduled")} == {unquote(field_path), []}
    end
  end

  # A retried submission, or the date it has typed again, moves nothing:
  # those Going stay Going, their confirmation being for that date.
  test "answers a reschedule to the date the event has with the event as stored, recording nothing and keeping those Going" do
    event = scheduled!()
    event_id = event.id.value
    interested!(event_id, [@going_id])
    going!(event_id, [@going_id])

    {:ok, stored} = EctoEventRepository.fetch(event.id)

    result = reschedule(event_id, @organizer_id, @drafted_stated_schedule)

    assert {result, roster(event), recorded("EventRescheduled")} ==
             {{:ok, stored}, [{@going_id, :going}], []}
  end

  # The prefilled form submitted unchanged, or a retried submission, once
  # the event started but before its end, while it is still Scheduled:
  # nothing moves, so the start having passed refuses nothing.
  test "answers a reschedule to the date the event has with the event as stored once its start has passed" do
    event = scheduled!()
    # The event starts at 16:00 UTC for 180 minutes.
    during_the_event = ~U[2027-06-12 17:00:00Z]
    {:ok, stored} = EctoEventRepository.fetch(event.id)

    result = reschedule(event.id.value, @organizer_id, @drafted_stated_schedule, during_the_event)

    assert {result, recorded("EventRescheduled")} == {{:ok, stored}, []}
  end

  # A correction of the time zone alone once the event started: the
  # moment people confirmed for does not move, and the event is still
  # Scheduled until its end, so the start having passed refuses nothing.
  test "stores a reschedule to another time zone alone once the start has passed, keeping those Going" do
    event = scheduled!()
    event_id = event.id.value
    interested!(event_id, [@going_id])
    going!(event_id, [@going_id])
    # The event starts at 16:00 UTC for 180 minutes.
    during_the_event = ~U[2027-06-12 17:00:00Z]

    same_moment_in_berlin = %{
      starts_at_local: "2027-06-12T18:00",
      time_zone: "Europe/Berlin",
      duration_minutes: 180
    }

    {:ok, rescheduled} =
      reschedule(event_id, @organizer_id, same_moment_in_berlin, during_the_event)

    assert {rescheduled.schedule.time_zone.name, roster(event),
            length(recorded("EventRescheduled"))} ==
             {"Europe/Berlin", [{@going_id, :going}], 1}
  end

  # Only the moment kept exempts a start that has passed: a longer event
  # starting when it started moves the moment people confirmed for.
  test "refuses a reschedule that changes the duration alone once the start has passed, naming the start" do
    event = scheduled!()
    # The event starts at 16:00 UTC for 180 minutes.
    during_the_event = ~U[2027-06-12 17:00:00Z]
    longer = %{@drafted_stated_schedule | duration_minutes: 240}

    {:error, {:invalid, field_path, _message}} =
      reschedule(event.id.value, @organizer_id, longer, during_the_event)

    assert {field_path, recorded("EventRescheduled")} == {[:schedule, :starts_at_local], []}
  end

  # The same moment stated in another zone (18:00 in Berlin is 18:00 in
  # Paris on June 12, 2027): the zone is stored and the change recorded
  # with the schedule it replaced, but those Going confirmed for that
  # moment, so they stay Going and the roster does not change.
  test "stores a reschedule to another time zone alone, at the same instant for as long, keeping those Going" do
    event = scheduled!()
    event_id = event.id.value
    interested!(event_id, [@going_id])
    going!(event_id, [@going_id])

    same_moment_in_berlin = %{
      starts_at_local: "2027-06-12T18:00",
      time_zone: "Europe/Berlin",
      duration_minutes: 180
    }

    expected_recorded = [
      {"EventRescheduled",
       %{
         "event_id" => event_id,
         "person_id" => @organizer_id,
         "schedule" => %{@drafted_schedule | "time_zone" => "Europe/Berlin"},
         "previous_schedule" => @drafted_schedule,
         "going_cleared_person_ids" => []
       }}
    ]

    {:ok, rescheduled} = reschedule(event_id, @organizer_id, same_moment_in_berlin)

    assert {rescheduled.schedule.time_zone.name, roster(event), last_recorded(event_id, 1)} ==
             {"Europe/Berlin", [{@going_id, :going}], expected_recorded}
  end

  # A reschedule to the date the event has stores nothing, and reads the
  # event again to answer it as stored: a cancel committed between the two
  # reads refuses it, as a reschedule made after the cancel would be.
  test "refuses a reschedule to the date the event has once a cancel committed before it read the event again" do
    event = scheduled!()

    LateEventRepository.compete_before_second_fetch(fn ->
      CancelEvent.run(EctoEventRepository, EctoDatePollRepository, %{
        event_id: event.id.value,
        acting_person_id: @organizer_id
      })
    end)

    result = late_reschedule(event.id.value, @drafted_stated_schedule)

    assert {result, recorded("EventRescheduled")} == {{:error, :already_cancelled}, []}
  end

  # Another organizer moves the date between this reschedule's read, which
  # found the date it asks for, and its second read: the last write wins,
  # so it is decided again from the date that one set, moving the event
  # back to the date asked for, never answering another date as success.
  test "moves the event back to the date asked for once another reschedule moved it before the reschedule read it again" do
    event = scheduled!()
    event_id = event.id.value
    other_schedule = %{@stated_schedule | starts_at_local: "2027-07-10T19:30"}
    drafted_starts_at = ~U[2027-06-12 16:00:00Z]

    LateEventRepository.compete_before_second_fetch(fn ->
      reschedule(event_id, @organizer_id, other_schedule)
    end)

    {:ok, rescheduled} = late_reschedule(event_id, @drafted_stated_schedule)

    assert {rescheduled.schedule.starts_at, starts_at(event),
            Enum.map(recorded("EventRescheduled"), & &1["schedule"]["starts_at"])} ==
             {drafted_starts_at, drafted_starts_at,
              ["2027-07-10T18:30:00Z", "2027-06-12T16:00:00Z"]}
  end

  # A cancel commits between this reschedule's read of the event, still
  # scheduled, and its write, which the repository then refuses: the
  # event read again is refused as a reschedule made after it would be,
  # and the cancel is never overwritten.
  test "refuses a reschedule that a cancel overtook, recording no EventRescheduled" do
    event = scheduled!()

    LateEventRepository.compete_before_reschedule(fn ->
      CancelEvent.run(EctoEventRepository, EctoDatePollRepository, %{
        event_id: event.id.value,
        acting_person_id: @organizer_id
      })
    end)

    result = late_reschedule(event.id.value, @stated_schedule)

    assert {result, recorded("EventRescheduled")} == {{:error, :already_cancelled}, []}
  end

  # The scheduler marks the event took place between this reschedule's
  # read and its write: refused as one made after it would be.
  test "refuses a reschedule that the marking as took place overtook, recording no EventRescheduled" do
    event = scheduled!()
    after_its_end = ~U[2027-06-12 19:00:01Z]

    LateEventRepository.compete_before_reschedule(fn ->
      %{marked: 1} = MarkEventsTookPlace.run(EctoEventRepository, after_its_end, 10)
    end)

    result = late_reschedule(event.id.value, @stated_schedule)

    assert {result, recorded("EventRescheduled")} == {{:error, :already_took_place}, []}
  end

  # A participant confirms Going between this reschedule's read of those
  # Going and its write: decided again, the reschedule turns them back
  # too, since their confirmation was for the old date.
  test "turns back a participant who confirmed Going after the reschedule read those Going" do
    event = scheduled!()
    event_id = event.id.value
    interested!(event_id, [@going_id, @interested_id])
    going!(event_id, [@going_id])
    LateEventRepository.compete_before_reschedule(fn -> going!(event_id, [@interested_id]) end)

    {:ok, _rescheduled} = late_reschedule(event_id, @stated_schedule)

    assert {roster(event), cleared(recorded("EventRescheduled"))} ==
             {[{@going_id, :interested}, {@interested_id, :interested}],
              [[@going_id, @interested_id]]}
  end

  # A participant Going clicks Interested between this reschedule's read
  # and its write: decided again, the reschedule names only those it
  # turned back.
  test "names only those still Going once a participant went back to Interested after the reschedule read them" do
    event = scheduled!()
    event_id = event.id.value
    interested!(event_id, [@going_id, @interested_id])
    going!(event_id, [@going_id, @interested_id])
    LateEventRepository.compete_before_reschedule(fn -> interested!(event_id, [@going_id]) end)

    {:ok, _rescheduled} = late_reschedule(event_id, @stated_schedule)

    assert cleared(recorded("EventRescheduled")) == [[@interested_id]]
  end

  # Two reschedules at once to different dates both store, the last one
  # to commit winning, each recording its EventRescheduled from the date
  # the one before it left.
  test "stores a reschedule that another reschedule overtook after it, from the date that one set" do
    event = scheduled!()
    event_id = event.id.value
    other_schedule = %{@stated_schedule | starts_at_local: "2027-07-10T19:30"}

    LateEventRepository.compete_before_reschedule(fn ->
      reschedule(event_id, @organizer_id, other_schedule)
    end)

    {:ok, rescheduled} = late_reschedule(event_id, @stated_schedule)

    assert {rescheduled.schedule.starts_at, starts_at(event),
            Enum.map(recorded("EventRescheduled"), & &1["previous_schedule"]["starts_at"])} ==
             {@starts_at, @starts_at, ["2027-06-12T16:00:00Z", "2027-07-10T18:30:00Z"]}
  end

  # Decided again after another reschedule, it numbers the schedule with
  # its own EventRescheduled, the Event version after the other one's, so
  # only its confirm request asks.
  test "numbers the schedule with its own EventRescheduled once decided again after another reschedule" do
    event = scheduled!()
    event_id = event.id.value
    other_schedule = %{@stated_schedule | starts_at_local: "2027-07-10T19:30"}
    published_version = 2
    expected_schedule_event_version = published_version + 2

    LateEventRepository.compete_before_reschedule(fn ->
      reschedule(event_id, @organizer_id, other_schedule)
    end)

    {:ok, rescheduled} = late_reschedule(event_id, @stated_schedule)

    assert {rescheduled.schedule_event_version, EctoEventRepository.fetch(event.id)} ==
             {expected_schedule_event_version, {:ok, rescheduled}}
  end

  defp reschedule(event_id, acting_person_id, schedule, now \\ @now),
    do:
      RescheduleEvent.run(
        EctoEventRepository,
        EctoParticipationRepository,
        %{event_id: event_id, acting_person_id: acting_person_id, schedule: schedule},
        now
      )

  defp late_reschedule(event_id, schedule),
    do:
      RescheduleEvent.run(
        LateEventRepository,
        EctoParticipationRepository,
        %{event_id: event_id, acting_person_id: @organizer_id, schedule: schedule},
        @now
      )

  defp starts_at(event) do
    {:ok, stored} = EctoEventRepository.fetch(event.id)
    stored.schedule.starts_at
  end

  defp roster(event) do
    for participation <- EctoParticipationRepository.roster(event.id),
        do: {participation.person_id.value, participation.status}
  end

  defp recorded(type),
    do:
      Repo.all(
        from row in OutboxRow,
          where: row.type == ^type,
          order_by: [row.transaction_id, row.sequence],
          select: row.payload
      )

  defp cleared(payloads), do: Enum.map(payloads, & &1["going_cleared_person_ids"])

  # The domain events about the event, in the order they were recorded,
  # from the last `count`.
  defp last_recorded(event_id, count) do
    Repo.all(
      from row in OutboxRow,
        where: fragment("?->>'event_id' = ?", row.payload, ^event_id),
        order_by: [row.transaction_id, row.sequence],
        select: {row.type, row.payload}
    )
    |> Enum.take(-count)
  end

  defp interested!(event_id, person_ids) do
    for person_id <- person_ids do
      {:ok, _interested} =
        DeclareInterest.run(EctoEventRepository, EctoParticipationRepository, %{
          event_id: event_id,
          acting_person_id: person_id
        })
    end
  end

  defp going!(event_id, person_ids) do
    for person_id <- person_ids do
      {:ok, _going} =
        ConfirmAttendance.run(EctoEventRepository, EctoParticipationRepository, %{
          event_id: event_id,
          acting_person_id: person_id
        })
    end
  end

  defp event!(:draft), do: draft!("fixed_date")

  defp event!(:gauging_interest), do: publish!(draft!("call_for_interest"))

  defp event!(:cancelled) do
    event = scheduled!()

    {:ok, cancelled} =
      CancelEvent.run(EctoEventRepository, EctoDatePollRepository, %{
        event_id: event.id.value,
        acting_person_id: @organizer_id
      })

    cancelled
  end

  # A fixed date, published: scheduled.
  defp scheduled!, do: publish!(draft!("fixed_date"))

  defp publish!(draft) do
    {:ok, published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{event_id: draft.id.value, acting_person_id: @organizer_id},
        @now
      )

    published
  end

  # A draft in `mode`, with its date: 18:00 in Paris on June 12, 2027, for
  # 180 minutes.
  defp draft!(mode) do
    {:ok, event, :drafted} =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{
          acting_person_id: @organizer_id,
          idempotency_key: "discord-interaction:" <> unique_snowflake(),
          discord_server_id: @discord_server_id,
          title: "Picnic by the lake",
          description: "Bring something to share.",
          mode: mode,
          schedule: %{
            starts_at_local: "2027-06-12T18:00",
            time_zone: "Europe/Paris",
            duration_minutes: 180
          }
        },
        @now
      )

    event
  end
end
