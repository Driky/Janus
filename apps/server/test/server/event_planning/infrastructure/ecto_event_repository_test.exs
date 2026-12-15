defmodule Server.EventPlanning.Infrastructure.EctoEventRepositoryTest do
  use Server.DataCase, async: true
  use ExUnitProperties

  import Server.EventVersionsFixture
  import Server.SnowflakeFixture

  alias Server.DomainEvents.OutboxRow
  alias Server.EventPlanning.Domain.ChannelId
  alias Server.EventPlanning.Domain.Description
  alias Server.EventPlanning.Domain.DiscordServerId
  alias Server.EventPlanning.Domain.DraftRequest
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventDuration
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.IdempotencyKey
  alias Server.EventPlanning.Domain.Participation
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.Place
  alias Server.EventPlanning.Domain.Schedule
  alias Server.EventPlanning.Domain.TimeZone
  alias Server.EventPlanning.Domain.Title
  alias Server.EventPlanning.Infrastructure.DraftRequestRecord
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.EctoParticipationRepository
  alias Server.EventPlanning.Infrastructure.EventRecord

  @drafter PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b")

  # The events of the copy of the events table plans are made against,
  # and the Discord servers they are spread over (see generic_plan/3).
  @planned_events 5_000
  @planned_discord_servers 200
  @reader PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d")
  @forum_channel_id ChannelId.new!("1578694137836732426")
  @now ~U[2026-12-06 12:00:00Z]
  @archiving_delay :timer.hours(48)
  @set_schedule %Schedule{
    starts_at: ~U[2027-07-03 17:30:00Z],
    time_zone: TimeZone.new!("Europe/Lisbon"),
    duration: EventDuration.new!(240)
  }

  # The outbox row is the durable record the bot's domain event stream reads.
  test "records the EventDrafted of an added draft in the outbox, naming the event and its mode" do
    event_id = Uniq.UUID.uuid7()
    {event, event_drafted} = draft(event_id)
    expected_rows = [{"EventDrafted", %{"event_id" => event_id, "mode" => "fixed_date"}}]

    :ok = EctoEventRepository.add_draft(event, request(event), [event_drafted])

    rows = Repo.all(from row in OutboxRow, select: {row.type, row.payload})
    assert rows == expected_rows
  end

  test "gives an added draft and its EventDrafted the first Event version" do
    event_id = Uniq.UUID.uuid7()
    {event, event_drafted} = draft(event_id)
    first_version = 1

    :ok = EctoEventRepository.add_draft(event, request(event), [event_drafted])

    assert versions(event_id) == {first_version, [first_version]}
  end

  test "fetches a drafted event equal to the one it added" do
    {event, event_drafted} = draft(Uniq.UUID.uuid7())

    :ok = EctoEventRepository.add_draft(event, request(event), [event_drafted])

    assert EctoEventRepository.fetch(event.id) == {:ok, event}
  end

  # A call for interest or a date poll has no start yet: its three
  # schedule columns are null, which the table's check allows.
  test "fetches an event stored with no schedule as one whose schedule is nil" do
    event_id = Uniq.UUID.uuid7()
    {drafted, _event_drafted} = draft(event_id)
    expected_event = %{drafted | mode: :call_for_interest, schedule: nil}

    Repo.insert!(%EventRecord{
      id: event_id,
      discord_server_id: drafted.discord_server_id.value,
      status: drafted.status,
      title: drafted.title.value,
      description: drafted.description.value,
      mode: :call_for_interest,
      organizer_ids: [@drafter.value]
    })

    assert EctoEventRepository.fetch(drafted.id) == {:ok, expected_event}
  end

  # add_draft is the one write of an event today; the request stands for
  # whatever drafted it, which only the use case relates to the event.
  test "stores an event with no schedule as null schedule columns" do
    {drafted, event_drafted} = draft(Uniq.UUID.uuid7())
    event = %{drafted | mode: :call_for_interest, schedule: nil}
    expected_columns = {nil, nil, nil}

    :ok = EctoEventRepository.add_draft(event, request(drafted), [event_drafted])

    record = Repo.get!(EventRecord, event.id.value)
    assert {record.starts_at, record.time_zone, record.duration_minutes} == expected_columns
  end

  # The place round trips through the repository, trimmed as the domain
  # keeps it.
  test "stores the place of an event, which a fetch reads back" do
    place = Place.new!("The boathouse, north shore")
    {drafted, event_drafted} = draft(Uniq.UUID.uuid7())
    :ok = EctoEventRepository.add_draft(drafted, request(drafted), [event_drafted])
    with_place = %{drafted | place: place}

    {:ok, ^with_place} = EctoEventRepository.set_place(with_place, [])

    assert EctoEventRepository.fetch(drafted.id) == {:ok, with_place}
  end

  test "finds no event under an ID no event has" do
    event_id = EventId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c")

    assert EctoEventRepository.fetch(event_id) == {:error, :not_found}
  end

  test "finds the request that drafted an event by its acting Person and idempotency key" do
    {event, event_drafted} = draft(Uniq.UUID.uuid7())
    request = request(event)
    :ok = EctoEventRepository.add_draft(event, request, [event_drafted])

    assert EctoEventRepository.find_draft_request(@drafter, request.idempotency_key) ==
             {:ok, request}
  end

  # A call for interest states no schedule, and its request keeps none.
  test "finds the request that drafted a call for interest, with no schedule" do
    {drafted, event_drafted} = draft(Uniq.UUID.uuid7())
    event = %{drafted | mode: :call_for_interest, schedule: nil}

    request = %{
      request(drafted)
      | mode: "call_for_interest",
        starts_at: nil,
        time_zone: nil,
        duration_minutes: nil
    }

    :ok = EctoEventRepository.add_draft(event, request, [event_drafted])

    assert EctoEventRepository.find_draft_request(@drafter, request.idempotency_key) ==
             {:ok, request}
  end

  # The requests table holds the schedule whole or absent, its duration
  # within the domain's bounds (1 minute to 30 days), as the events table
  # does, should anything write past the repository.
  for {label, schedule_columns} <- [
        {"a start with no zone or duration", %{starts_at: ~U[2027-06-12 16:00:00Z]}},
        {"a zone with no start", %{time_zone: "Europe/Paris", duration_minutes: 180}},
        {"a duration of no minutes",
         %{starts_at: ~U[2027-06-12 16:00:00Z], time_zone: "Europe/Paris", duration_minutes: 0}},
        {"a duration over 30 days",
         %{
           starts_at: ~U[2027-06-12 16:00:00Z],
           time_zone: "Europe/Paris",
           duration_minutes: 43_201
         }}
      ] do
    test "the draft requests table refuses #{label}" do
      {event, event_drafted} = draft(Uniq.UUID.uuid7())
      :ok = EctoEventRepository.add_draft(event, request(event), [event_drafted])

      row =
        Map.merge(
          %{
            acting_person_id: @drafter.value,
            idempotency_key: new_idempotency_key().value,
            event_id: event.id.value,
            discord_server_id: event.discord_server_id.value,
            title: event.title.value,
            description: event.description.value,
            mode: "call_for_interest",
            inserted_at: DateTime.utc_now()
          },
          unquote(Macro.escape(schedule_columns))
        )

      error =
        assert_raise Postgrex.Error, fn ->
          Repo.insert_all(DraftRequestRecord, [row])
        end

      assert error.postgres.code == :check_violation
    end
  end

  test "finds no request under a key the acting Person never used" do
    other_key = IdempotencyKey.new!("discord-interaction:1300000000000000021")
    {event, event_drafted} = draft(Uniq.UUID.uuid7())
    :ok = EctoEventRepository.add_draft(event, request(event), [event_drafted])

    assert EctoEventRepository.find_draft_request(@drafter, other_key) == {:error, :not_found}
  end

  # The second of two requests with one key that raced: neither its event
  # nor its EventDrafted may stay behind.
  test "refuses a draft under a key the acting Person already used, storing nothing of it" do
    {first, first_drafted} = draft(Uniq.UUID.uuid7())
    {second, second_drafted} = draft(Uniq.UUID.uuid7())
    idempotency_key = new_idempotency_key()
    :ok = EctoEventRepository.add_draft(first, request(first, idempotency_key), [first_drafted])
    expected_event_count = 1
    expected_outbox_count = 1

    result =
      EctoEventRepository.add_draft(second, request(second, idempotency_key), [second_drafted])

    assert {result, Repo.aggregate(EventRecord, :count), Repo.aggregate(OutboxRow, :count)} ==
             {{:error, :idempotency_key_taken}, expected_event_count, expected_outbox_count}
  end

  test "records the EventPublished of a published event in the outbox, after its EventDrafted" do
    event_id = Uniq.UUID.uuid7()
    {published, event_published} = published!(event_id)

    expected_rows = [
      {"EventDrafted", %{"event_id" => event_id, "mode" => "fixed_date"}},
      {"EventPublished", %{"event_id" => event_id}}
    ]

    {:ok, _published} = EctoEventRepository.publish(published, [event_published])

    rows =
      Repo.all(from row in OutboxRow, order_by: row.sequence, select: {row.type, row.payload})

    assert rows == expected_rows
  end

  test "advances the Event version by one with the EventPublished of a publish" do
    event_id = Uniq.UUID.uuid7()
    {published, event_published} = published!(event_id)
    expected_versions = {2, [1, 2]}

    {:ok, _published} = EctoEventRepository.publish(published, [event_published])

    assert versions(event_id) == expected_versions
  end

  # The date people confirm for is the one the EventPublished fixed: the
  # bot's Going and Can't make it carry its Event version.
  test "numbers the schedule of a published fixed date with the Event version of its EventPublished" do
    event_id = Uniq.UUID.uuid7()
    {published, event_published} = published!(event_id)
    expected_schedule_event_version = 2

    {:ok, _published} = EctoEventRepository.publish(published, [event_published])

    {:ok, stored} = EctoEventRepository.fetch(published.id)
    assert stored.schedule_event_version == expected_schedule_event_version
  end

  # A call for interest's date is tentative: nobody confirms Going for it
  # until its date is set, which numbers it.
  test "leaves the tentative date of a published call for interest unnumbered" do
    gauging_interest = gauging_interest!(Uniq.UUID.uuid7())

    {:ok, stored} = EctoEventRepository.fetch(gauging_interest.id)

    assert stored.schedule_event_version == nil
  end

  for {label, only_while_draft} <- [
        {"a cancel", false},
        {"a cancel given only while a draft", true}
      ] do
    test "advances the Event version by one with the EventCancelled of #{label}" do
      only_while_draft = unquote(only_while_draft)
      event_id = Uniq.UUID.uuid7()
      {event, event_drafted} = draft(event_id)
      :ok = EctoEventRepository.add_draft(event, request(event), [event_drafted])
      {:ok, cancelled, event_cancelled} = Event.cancel(event, @drafter)
      expected_versions = {2, [1, 2]}

      {:ok, _cancelled} =
        EctoEventRepository.cancel(cancelled, nil, event_cancelled,
          only_while_draft: only_while_draft
        )

      assert versions(event_id) == expected_versions
    end
  end

  # The archiving delay runs from the instant the run marked it, kept to
  # the microsecond, as the run's clock gives it.
  test "stores the instant an event was marked as took place, which a fetch reads back" do
    event_id = Uniq.UUID.uuid7()
    {published, event_published} = published!(event_id)
    {:ok, _published} = EctoEventRepository.publish(published, [event_published])
    marked_at = ~U[2027-06-13 12:00:00.123456Z]
    {:ok, took_place, event_took_place} = Event.mark_took_place(published, marked_at)

    :ok = EctoEventRepository.mark_took_place(took_place, event_took_place)

    {:ok, stored} = EctoEventRepository.fetch(took_place.id)
    assert stored.took_place_at == marked_at
  end

  test "advances the Event version by one with the EventTookPlace of an event marked took place" do
    event_id = Uniq.UUID.uuid7()
    {published, event_published} = published!(event_id)
    {:ok, _published} = EctoEventRepository.publish(published, [event_published])
    after_its_end = ~U[2027-06-13 12:00:00Z]
    {:ok, took_place, event_took_place} = Event.mark_took_place(published, after_its_end)
    expected_versions = {3, [1, 2, 3]}

    :ok = EctoEventRepository.mark_took_place(took_place, event_took_place)

    assert versions(event_id) == expected_versions
  end

  test "advances the Event version by one with the PlaceSet of a place set" do
    event_id = Uniq.UUID.uuid7()
    {drafted, event_drafted} = draft(event_id)
    :ok = EctoEventRepository.add_draft(drafted, request(drafted), [event_drafted])
    place = Place.new!("The boathouse, north shore")
    {:ok, with_place, place_set} = Event.set_place(drafted, place, @drafter)
    expected_versions = {2, [1, 2]}

    {:ok, _with_place} = EctoEventRepository.set_place(with_place, place_set)

    assert versions(event_id) == expected_versions
  end

  # A call for interest whose date was set reads back with its date
  # fixed, never tentative again.
  test "stores the date set on an event, which a fetch reads back scheduled with its date fixed" do
    gauging_interest = gauging_interest!(Uniq.UUID.uuid7())
    {:ok, scheduled, event_scheduled} = Event.set_date(gauging_interest, @set_schedule, @drafter)

    {:ok, _stored} = EctoEventRepository.set_date(scheduled, nil, event_scheduled)

    assert EctoEventRepository.fetch(scheduled.id) ==
             {:ok, %{scheduled | schedule_event_version: 3, date_changed_since_publishing: true}}
  end

  # A set date that read the event gauging interest, while another set
  # date or a cancel committed since: its EventScheduled may not stay
  # behind, and the other write is not overwritten.
  for {label, competing} <- [{"set a date first", :set_date}, {"cancelled it", :cancel}] do
    test "refuses to set the date of an event once another write #{label}, storing nothing of it" do
      gauging_interest = gauging_interest!(Uniq.UUID.uuid7())
      competed = compete!(unquote(competing), gauging_interest)
      outbox_count = Repo.aggregate(OutboxRow, :count)

      {:ok, scheduled, event_scheduled} =
        Event.set_date(gauging_interest, @set_schedule, @drafter)

      result = EctoEventRepository.set_date(scheduled, nil, event_scheduled)

      assert {result, Repo.aggregate(OutboxRow, :count),
              EctoEventRepository.fetch(gauging_interest.id)} ==
               {{:error, :changed_since_read}, outbox_count, {:ok, competed}}
    end
  end

  test "advances the Event version by one with the EventScheduled of a date set" do
    event_id = Uniq.UUID.uuid7()
    gauging_interest = gauging_interest!(event_id)
    {:ok, scheduled, event_scheduled} = Event.set_date(gauging_interest, @set_schedule, @drafter)
    expected_versions = {3, [1, 2, 3]}

    {:ok, _scheduled} = EctoEventRepository.set_date(scheduled, nil, event_scheduled)

    assert versions(event_id) == expected_versions
  end

  test "numbers the schedule a date set sets with the Event version of its EventScheduled" do
    gauging_interest = gauging_interest!(Uniq.UUID.uuid7())
    {:ok, scheduled, event_scheduled} = Event.set_date(gauging_interest, @set_schedule, @drafter)
    expected_schedule_event_version = 3

    {:ok, stored} = EctoEventRepository.set_date(scheduled, nil, event_scheduled)

    assert {stored.schedule_event_version, EctoEventRepository.fetch(scheduled.id)} ==
             {expected_schedule_event_version, {:ok, stored}}
  end

  # The post is drawn again for the date set, with numbered buttons: one
  # with no number was drawn for the tentative date.
  test "stores that a date set changed the date since publishing" do
    gauging_interest = gauging_interest!(Uniq.UUID.uuid7())
    {:ok, scheduled, event_scheduled} = Event.set_date(gauging_interest, @set_schedule, @drafter)

    {:ok, stored} = EctoEventRepository.set_date(scheduled, nil, event_scheduled)

    assert {stored.date_changed_since_publishing, EctoEventRepository.fetch(scheduled.id)} ==
             {true, {:ok, stored}}
  end

  # The new date and those it turns back to Interested commit together,
  # each participant keeping their place on the roster, and its domain
  # events take the Event versions after the last one.
  test "stores a reschedule, turning the Going participants Interested in their place on the roster" do
    event_id = Uniq.UUID.uuid7()
    scheduled = scheduled!(event_id)
    [first, second, third] = participants = [person_id(), person_id(), person_id()]
    interested!(scheduled, participants)
    going!(scheduled, [first, third])

    {:ok, rescheduled, recorded} =
      Event.reschedule(scheduled, @set_schedule, @drafter, [first, third])

    expected_roster = [{first, :interested}, {second, :interested}, {third, :interested}]
    expected_versions = {14, Enum.to_list(1..14)}

    {:ok, stored} =
      EctoEventRepository.reschedule(
        rescheduled,
        scheduled.schedule,
        [first, third],
        turned_back(scheduled, [first, third]),
        recorded
      )

    assert {stored, roster(event_id), versions(event_id)} ==
             {%{rescheduled | schedule_event_version: 13, date_changed_since_publishing: true},
              expected_roster, expected_versions}
  end

  # The EventRescheduled sets the schedule, and the RosterChanged after it
  # takes the Event version after its own.
  test "numbers the schedule a reschedule sets with the Event version of its EventRescheduled" do
    event_id = Uniq.UUID.uuid7()
    scheduled = scheduled!(event_id)
    going = person_id()
    interested!(scheduled, [going])
    going!(scheduled, [going])
    {:ok, rescheduled, recorded} = Event.reschedule(scheduled, @set_schedule, @drafter, [going])
    expected_schedule_event_version = 7

    {:ok, stored} =
      EctoEventRepository.reschedule(
        rescheduled,
        scheduled.schedule,
        [going],
        turned_back(scheduled, [going]),
        recorded
      )

    assert {stored.schedule_event_version, versions(event_id)} ==
             {expected_schedule_event_version, {8, Enum.to_list(1..8)}}
  end

  # The post is drawn again for the new date, with numbered buttons: one
  # with no number was drawn for the date publishing set.
  test "stores that a reschedule moving the moment changed the date since publishing" do
    scheduled = scheduled!(Uniq.UUID.uuid7())
    {:ok, rescheduled, recorded} = Event.reschedule(scheduled, @set_schedule, @drafter, [])

    {:ok, stored} =
      EctoEventRepository.reschedule(rescheduled, scheduled.schedule, [], [], recorded)

    assert {stored.date_changed_since_publishing, EctoEventRepository.fetch(scheduled.id)} ==
             {true, {:ok, stored}}
  end

  # A change of time zone alone keeps the moment people confirmed for, so
  # the buttons drawn for it still confirm it, and no confirm request asks
  # again.
  test "keeps the number of the schedule, set by publishing, for a reschedule to another time zone alone, at the same instant for as long" do
    event_id = Uniq.UUID.uuid7()
    scheduled = scheduled!(event_id)
    same_moment_elsewhere = %{scheduled.schedule | time_zone: TimeZone.new!("Europe/Berlin")}

    {:ok, rescheduled, recorded} =
      Event.reschedule(scheduled, same_moment_elsewhere, @drafter, [])

    {:ok, stored} =
      EctoEventRepository.reschedule(rescheduled, scheduled.schedule, [], [], recorded)

    assert {stored.schedule, stored.schedule_event_version, stored.date_changed_since_publishing} ==
             {same_moment_elsewhere, scheduled.schedule_event_version, false}
  end

  # A reschedule that read the event and those Going, while another write
  # committed since: its domain events may not stay behind, the other
  # write is not overwritten, and nobody is turned back to Interested on
  # a roster it did not read.
  for {label, competing} <- [
        {"cancelled it", :cancel},
        {"rescheduled it", :reschedule},
        {"confirmed another participant Going", :going},
        {"turned a participant Going back to Interested", :interested}
      ] do
    test "refuses to store a reschedule once another write #{label}, storing nothing of it" do
      event_id = Uniq.UUID.uuid7()
      scheduled = scheduled!(event_id)
      [going, interested] = participants = [person_id(), person_id()]
      interested!(scheduled, participants)
      going!(scheduled, [going])
      competed = compete_reschedule!(unquote(competing), scheduled, going, interested)
      outbox_count = Repo.aggregate(OutboxRow, :count)

      {:ok, rescheduled, recorded} =
        Event.reschedule(scheduled, @set_schedule, @drafter, [going])

      result =
        EctoEventRepository.reschedule(
          rescheduled,
          scheduled.schedule,
          [going],
          turned_back(scheduled, [going]),
          recorded
        )

      assert {result, Repo.aggregate(OutboxRow, :count), EctoEventRepository.fetch(scheduled.id),
              roster(event_id)} ==
               {{:error, :changed_since_read}, outbox_count, {:ok, competed.event},
                competed.roster}
    end
  end

  # The store numbers the schedule the publish of a fixed date sets, so
  # the event it answers and reads back is the one published with that
  # number.
  test "fetches a published event equal to the one it stored, with its forum post reference" do
    {published, event_published} = published!(Uniq.UUID.uuid7())
    expected_event = %{published | schedule_event_version: 2}

    {:ok, stored} = EctoEventRepository.publish(published, [event_published])

    assert {stored, EctoEventRepository.fetch(published.id)} ==
             {expected_event, {:ok, expected_event}}
  end

  # The second of two publishes of one draft that raced: it read a draft,
  # but the stored event no longer is one, and its EventPublished may not
  # stay behind.
  test "refuses to publish an event stored as no longer a draft, storing nothing of it" do
    {published, event_published} = published!(Uniq.UUID.uuid7())
    {:ok, _published} = EctoEventRepository.publish(published, [event_published])
    expected_outbox_count = 2

    result = EctoEventRepository.publish(published, [event_published])

    assert {result, Repo.aggregate(OutboxRow, :count)} ==
             {{:error, :not_a_draft}, expected_outbox_count}
  end

  test "advances the Event version by one with the EventArchived of an archiving" do
    event_id = Uniq.UUID.uuid7()
    took_place = took_place!(event_id)

    {:ok, archived, event_archived} =
      Event.archive(took_place, archived_at(took_place), @archiving_delay)

    expected_versions = {4, [1, 2, 3, 4]}

    :ok = EctoEventRepository.archive(archived, event_archived)

    assert versions(event_id) == expected_versions
  end

  # The outbox row is what the bot draws the post of a Done event from:
  # the status and its EventArchived commit together.
  test "stores an archived event as done, with its EventArchived after its EventTookPlace" do
    event_id = Uniq.UUID.uuid7()
    took_place = took_place!(event_id)

    {:ok, archived, recorded} =
      Event.archive(took_place, archived_at(took_place), @archiving_delay)

    expected = {:done, {"EventArchived", %{"event_id" => event_id}}}

    :ok = EctoEventRepository.archive(archived, recorded)

    {:ok, stored} = EctoEventRepository.fetch(archived.id)

    last_row =
      Repo.one(
        from row in OutboxRow,
          order_by: [desc: row.sequence],
          limit: 1,
          select: {row.type, row.payload}
      )

    assert {stored.status, last_row} == expected
  end

  # The second of two archivings of one event at once (a replay, two
  # servers side by side during a deploy): it read the event as took
  # place, but the stored one is done already, and its EventArchived may
  # not stay behind.
  test "refuses to archive an event stored as no longer took place, storing nothing of it" do
    took_place = took_place!(Uniq.UUID.uuid7())

    {:ok, archived, recorded} =
      Event.archive(took_place, archived_at(took_place), @archiving_delay)

    :ok = EctoEventRepository.archive(archived, recorded)
    expected_outbox_count = Repo.aggregate(OutboxRow, :count)

    result = EctoEventRepository.archive(archived, recorded)

    assert {result, Repo.aggregate(OutboxRow, :count)} ==
             {{:error, :not_took_place}, expected_outbox_count}
  end

  test "stores the post of a published event that has none yet" do
    post_id = ChannelId.new!("1578694137836732500")
    {published, event_published} = published!(Uniq.UUID.uuid7())
    {:ok, stored} = EctoEventRepository.publish(published, [event_published])
    {:ok, expected_event} = Event.record_forum_post(stored, post_id)

    :ok = EctoEventRepository.record_forum_post(published.id, post_id)

    assert EctoEventRepository.fetch(published.id) == {:ok, expected_event}
  end

  # First writer wins, in the statement itself: of two records of
  # different posts that both read the event before either wrote, the
  # second finds a post already there and changes nothing.
  test "leaves the post already stored when it is asked to store another" do
    post_id = ChannelId.new!("1578694137836732500")
    other_post_id = ChannelId.new!("1578694137836732501")
    {published, event_published} = published!(Uniq.UUID.uuid7())
    {:ok, stored} = EctoEventRepository.publish(published, [event_published])
    :ok = EctoEventRepository.record_forum_post(published.id, post_id)
    {:ok, expected_event} = Event.record_forum_post(stored, post_id)

    :ok = EctoEventRepository.record_forum_post(published.id, other_post_id)

    assert EctoEventRepository.fetch(published.id) == {:ok, expected_event}
  end

  # The table holds the forum post reference's rules too, should anything
  # write past the repository: a forum channel exactly when the event is
  # past the draft, a post only with a forum channel, both snowflakes.
  for {label, status, forum_channel_id, forum_post_id} <- [
        {"a draft with a forum channel", :draft, "1578694137836732426", nil},
        {"a published event with no forum channel", :scheduled, nil, nil},
        {"a post with no forum channel", :draft, nil, "1578694137836732500"},
        {"a forum channel that is no snowflake", :scheduled, "01578694137836732426", nil},
        {"a post that is no snowflake", :scheduled, "1578694137836732426", "forum-post"}
      ] do
    test "the table refuses #{label}" do
      row = %{
        id: "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c",
        discord_server_id: "1100000000000000001",
        status: unquote(status),
        title: "Picnic by the lake",
        description: "",
        mode: :call_for_interest,
        organizer_ids: [@drafter.value],
        forum_channel_id: unquote(forum_channel_id),
        forum_post_id: unquote(forum_post_id),
        inserted_at: DateTime.utc_now(),
        updated_at: DateTime.utc_now()
      }

      error =
        assert_raise Postgrex.Error, fn ->
          Repo.insert_all({"events", EventRecord}, [row], prefix: "event_planning")
        end

      assert error.postgres.code == :check_violation
    end
  end

  # The read and the domain agree on which events are due: an event whose
  # archiving delay ends at the current instant is not due yet, and an
  # event done already, or one that has not taken place, is never read.
  # The one marked first has waited longest.
  test "reads the events that took place whose archiving delay has passed, the one marked first first" do
    archiving_delay = :timer.hours(48)
    limit = 100
    now = ~U[2027-06-20 12:00:00Z]
    due_now = DateTime.add(now, -archiving_delay, :millisecond)
    later = took_place!(Uniq.UUID.uuid7(), DateTime.add(due_now, -1, :second))
    earlier = took_place!(Uniq.UUID.uuid7(), DateTime.add(due_now, -2, :second))
    _not_due = took_place!(Uniq.UUID.uuid7(), due_now)
    _done = done!(Uniq.UUID.uuid7(), DateTime.add(due_now, -3, :second), now, archiving_delay)
    {_scheduled, _event_published} = published!(Uniq.UUID.uuid7())
    expected_read = [{:ok, earlier.id}, {:ok, later.id}]

    {read, _cursor} = EctoEventRepository.due_for_archiving(now, archiving_delay, nil, limit)

    assert Enum.map(read, fn {:ok, event} -> {:ok, event.id} end) == expected_read
  end

  # A run reads a batch at a time, each from where the one before
  # stopped, so an event it left took place, its archiving failed, is not
  # read again in the same run.
  test "reads on past the cursor of the events due for archiving read before" do
    archiving_delay = :timer.hours(48)
    limit = 1
    now = ~U[2027-06-20 12:00:00Z]
    due_now = DateTime.add(now, -archiving_delay, :millisecond)
    _first = took_place!(Uniq.UUID.uuid7(), DateTime.add(due_now, -2, :second))
    second = took_place!(Uniq.UUID.uuid7(), DateTime.add(due_now, -1, :second))

    {_first_read, cursor} =
      EctoEventRepository.due_for_archiving(now, archiving_delay, nil, limit)

    expected_read = [{:ok, second.id}]

    {read, _cursor} = EctoEventRepository.due_for_archiving(now, archiving_delay, cursor, limit)

    assert Enum.map(read, fn {:ok, event} -> {:ok, event.id} end) == expected_read
  end

  # The ends are computed in UTC with no time zone: the wall time of an
  # instant in another zone would move the cutoff by its offset.
  test "refuses to read the ended scheduled events at an instant outside UTC" do
    limit = 100
    in_paris = DateTime.shift_zone!(@now, "Europe/Paris")

    assert_raise FunctionClauseError, fn ->
      EctoEventRepository.ended_scheduled(in_paris, nil, limit)
    end
  end

  # The record reads the start in whole seconds, so a fraction stored by
  # SQL, a migration or a backfill would make the event's date, as read,
  # differ from the stored one: the mark, conditional on the date read,
  # would then skip the event at every run, leaving it scheduled for ever.
  # The table refuses such a start.
  test "the table refuses a start with a fraction of a second" do
    fraction = 0.5
    {event, event_drafted} = draft(Uniq.UUID.uuid7())
    :ok = EctoEventRepository.add_draft(event, request(event), [event_drafted])

    error =
      assert_raise Postgrex.Error, fn ->
        Repo.query!(
          "UPDATE event_planning.events " <>
            "SET starts_at = starts_at + make_interval(secs => $1) WHERE id = $2",
          [fraction, Ecto.UUID.dump!(event.id.value)]
        )
      end

    assert error.postgres.code == :check_violation
  end

  # The domain's Place keeps a place trimmed of the whitespace around it,
  # Unicode's included, and answers none for a blank one, so a place
  # written past the repository, by SQL, a migration or a backfill, that
  # is blank or untrimmed is refused. The grapheme bound stays in the
  # domain: Postgres counts no graphemes.
  for {label, place} <- [
        {"an empty place", ""},
        {"a place of whitespace only", " \t "},
        {"a place with a space before it", " The lakeside pavilion"},
        {"a place with a no-break space after it", "The lakeside pavilion\u00A0"},
        {"a place with an ideographic space after it", "The lakeside pavilion\u3000"}
      ] do
    test "the table refuses #{label}" do
      {event, event_drafted} = draft(Uniq.UUID.uuid7())
      :ok = EctoEventRepository.add_draft(event, request(event), [event_drafted])

      error =
        assert_raise Postgrex.Error, fn ->
          Repo.query!(
            "UPDATE event_planning.events SET place = $1 WHERE id = $2",
            [unquote(place), Ecto.UUID.dump!(event.id.value)]
          )
        end

      assert error.postgres.code == :check_violation
    end
  end

  # The check must never refuse a place the domain keeps: Place trims the
  # code points of Unicode's White_Space property one by one, so whatever
  # surrounds or follows them, a combining mark that joins a space into
  # one character as people see it included, the place kept starts and
  # ends with none of them.
  property "the table stores every place the domain keeps" do
    {event, event_drafted} = draft(Uniq.UUID.uuid7())
    :ok = EctoEventRepository.add_draft(event, request(event), [event_drafted])
    event_id = Ecto.UUID.dump!(event.id.value)

    check all place <- kept_place() do
      assert %Postgrex.Result{num_rows: 1} =
               Repo.query!("UPDATE event_planning.events SET place = $1 WHERE id = $2", [
                 place.value,
                 event_id
               ])
    end
  end

  # A partial index serves a query only when the planner can prove its
  # predicate from the query's. Under a generic plan, which a statement
  # prepared and run often can end up with, the parameters are unknown,
  # so the status must be the literal the index names. The query is
  # planned against a copy of the events table whose statistics the test
  # sets (see generic_plan/3), with sequential scans turned off, so a plan
  # reading the index must exist for it to be planned without one.
  # The first batch's read starts from the oldest end; every later one
  # adds the cursor's row comparison, and is the read a run repeats most.
  for {label, cursor} <- [
        {"the first batch", nil},
        {"a later batch, past a cursor",
         {~N[2027-06-12 19:00:00.000000], "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"}}
      ] do
    test "reads #{label} of the ended scheduled events along the partial index of the scheduled events by their end, under a generic plan" do
      index = "events_scheduled_by_end_index"
      limit = 100
      handler_id = {__MODULE__, make_ref()}

      :ok =
        :telemetry.attach(
          handler_id,
          [:server, :repo, :query],
          &__MODULE__.forward_own_query/4,
          self()
        )

      on_exit(fn -> :telemetry.detach(handler_id) end)
      _events = EctoEventRepository.ended_scheduled(@now, unquote(Macro.escape(cursor)), limit)
      assert_received {:query, sql, params}
      plan = generic_plan(sql, params, [:seqscan])
      assert plan =~ "Index Scan using #{index}"
    end
  end

  # The archiving job reads the events due for archiving the same way, a
  # batch at a time, along the partial index of the events that took
  # place by the instant they did. Planned as above.
  for {label, cursor} <- [
        {"the first batch", nil},
        {"a later batch, past a cursor",
         {~U[2027-06-12 19:00:00.000000Z], "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"}}
      ] do
    test "reads #{label} of the events due for archiving along the partial index of the events that took place by when they did, under a generic plan" do
      index = "events_took_place_by_took_place_at_index"
      archiving_delay = :timer.hours(48)
      limit = 100
      handler_id = {__MODULE__, make_ref()}

      :ok =
        :telemetry.attach(
          handler_id,
          [:server, :repo, :query],
          &__MODULE__.forward_own_query/4,
          self()
        )

      on_exit(fn -> :telemetry.detach(handler_id) end)

      _events =
        EctoEventRepository.due_for_archiving(
          @now,
          archiving_delay,
          unquote(Macro.escape(cursor)),
          limit
        )

      assert_received {:query, sql, params}
      plan = generic_plan(sql, params, [:seqscan])
      assert plan =~ "Index Scan using #{index}"
    end
  end

  # A Discord server's events, newest drafted first, are read along the
  # index of the events by their Discord server and ID, backward, so a
  # read stops at its limit rather than sort the Discord server's events
  # first. The title's match, a substring in any case, no B-tree serves,
  # so the read filters the index's rows by it. Planned as above, for a
  # reader with a Person, whose visibility adds their drafts, with
  # sequential scans, bitmap scans and sorts turned off, so what this
  # proves is that a plan reading the index in the query's order exists
  # for it, with no Sort node. The copy's statistics are not production's
  # either: they stand for many events over many Discord servers, so the
  # index under test does not tie with reading the primary key backward
  # and filtering it, as it does on a table that looks empty.
  test "finds events by title along the index of the events by their Discord server and ID, under a generic plan" do
    index = "events_by_discord_server_index"
    limit = 25
    handler_id = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach(
        handler_id,
        [:server, :repo, :query],
        &__MODULE__.forward_own_query/4,
        self()
      )

    on_exit(fn -> :telemetry.detach(handler_id) end)

    _events =
      EctoEventRepository.find_by_title(
        DiscordServerId.new!(unique_snowflake()),
        @drafter,
        "games",
        limit
      )

    assert_received {:query, sql, params}
    plan = generic_plan(sql, params, [:seqscan, :bitmapscan, :sort])
    assert plan =~ "Index Scan Backward using #{index}"
  end

  # A page of the event list reads the same index, backward for the first
  # page and the older events after a cursor, forward for the newer ones
  # before it, so each read stops at its limit; planned as above, so this
  # too proves that such a plan exists, with no Sort node, not that the
  # planner prefers it under real statistics.
  for {label, page, scan} <- [
        {"the first page", :first, "Index Scan Backward using"},
        {"the older events after an EventId", :older_than, "Index Scan Backward using"},
        {"the newer events before an EventId", :newer_than, "Index Scan using"}
      ] do
    test "lists #{label} along the index of the events by their Discord server and ID, under a generic plan" do
      index = "events_by_discord_server_index"
      limit = 25
      cursor = EventId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5e")
      page = page(unquote(page), cursor)
      handler_id = {__MODULE__, make_ref()}

      :ok =
        :telemetry.attach(
          handler_id,
          [:server, :repo, :query],
          &__MODULE__.forward_own_query/4,
          self()
        )

      on_exit(fn -> :telemetry.detach(handler_id) end)

      _page =
        EctoEventRepository.list_page(
          DiscordServerId.new!(unique_snowflake()),
          @drafter,
          page,
          limit
        )

      [{sql, params}] = Enum.filter(received_queries(), &read?/1)
      plan = generic_plan(sql, params, [:seqscan, :bitmapscan, :sort])
      assert plan =~ "#{unquote(scan)} #{index}"
    end
  end

  # A page from a cursor also checks whether any event the reader may see
  # lies on the cursor's side, in the same statement: the page reads the
  # index one way and the check reads it from the cursor outward, the
  # other way, stopping at the first such event, so the one plan holds a
  # backward and a forward scan of the index. Planned as above, proving
  # that such a plan exists, not that the planner prefers it under real
  # statistics.
  for {label, side} <- [
        {"the older events after an EventId", :older_than},
        {"the newer events before an EventId", :newer_than}
      ] do
    test "lists #{label} and checks what lies beyond them along the index of the events by their Discord server and ID, both ways, under a generic plan" do
      index = "events_by_discord_server_index"
      limit = 25
      cursor = EventId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5e")
      backward_scan = "Index Scan Backward using #{index}"
      forward_scan = "Index Scan using #{index}"
      handler_id = {__MODULE__, make_ref()}

      :ok =
        :telemetry.attach(
          handler_id,
          [:server, :repo, :query],
          &__MODULE__.forward_own_query/4,
          self()
        )

      on_exit(fn -> :telemetry.detach(handler_id) end)

      _page =
        EctoEventRepository.list_page(
          DiscordServerId.new!(unique_snowflake()),
          @drafter,
          {unquote(side), cursor},
          limit
        )

      [{sql, params}] = Enum.filter(received_queries(), &read?/1)
      plan = generic_plan(sql, params, [:seqscan, :bitmapscan, :sort])
      assert {plan =~ backward_scan, plan =~ forward_scan} == {true, true}
    end
  end

  # A page from a cursor reads the page and checks whether events lie
  # beyond the cursor in one statement, so both come from one snapshot at
  # any isolation level, inside a transaction or not: an event drafted or
  # published meanwhile cannot make the page and what it says lies beyond
  # it disagree.
  for {label, side} <- [
        {"the older events after an EventId", :older_than},
        {"the newer events before an EventId", :newer_than}
      ] do
    test "lists #{label} and checks what lies beyond them in one statement" do
      limit = 25
      cursor = EventId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5e")
      expected_statements = ["SELECT"]
      handler_id = {__MODULE__, make_ref()}

      :ok =
        :telemetry.attach(
          handler_id,
          [:server, :repo, :query],
          &__MODULE__.forward_own_query/4,
          self()
        )

      on_exit(fn -> :telemetry.detach(handler_id) end)

      _page =
        EctoEventRepository.list_page(
          DiscordServerId.new!(unique_snowflake()),
          @drafter,
          {unquote(side), cursor},
          limit
        )

      :telemetry.detach(handler_id)
      assert Enum.map(received_queries(), &statement/1) == expected_statements
    end
  end

  # A caller may read a page inside a transaction of its own that has
  # read already, at Postgres's default level, as a transaction outside
  # the tests runs; the page then reads in that transaction's snapshot.
  test "lists the older events after a cursor inside a transaction that has read already" do
    discord_server_id = unique_snowflake()
    limit = 25
    [oldest, older, cursor, newer] = event_ids(4)

    _published =
      for event_id <- [oldest, older, cursor, newer],
          do: store!(:published, discord_server_id, event_id)

    expected = {:ok, %{event_ids: [older, oldest], has_older: false, has_newer: true}}

    listed =
      Repo.transaction(fn ->
        _read = Repo.query!("SELECT 1")

        discord_server_id
        |> DiscordServerId.new!()
        |> EctoEventRepository.list_page(@reader, {:older_than, EventId.new!(cursor)}, limit)
        |> summary()
      end)

    assert listed == expected
  end

  # The pages below are read by @reader, who organizes none of the events
  # stored, all drafted by @drafter: @drafter's drafts are events @reader
  # may not see.
  test "says no older events lie beyond a full first page when the only older ones are drafts the reader may not see" do
    discord_server_id = unique_snowflake()
    limit = 25
    [first_draft, second_draft | published] = event_ids(limit + 2)

    _drafts =
      for event_id <- [first_draft, second_draft], do: store!(:draft, discord_server_id, event_id)

    _published = for event_id <- published, do: store!(:published, discord_server_id, event_id)
    expected = %{event_ids: Enum.reverse(published), has_older: false, has_newer: false}

    page =
      EctoEventRepository.list_page(
        DiscordServerId.new!(discord_server_id),
        @reader,
        :first,
        limit
      )

    assert summary(page) == expected
  end

  test "says no newer events lie beyond a full page of newer events when the only newer ones are drafts the reader may not see" do
    discord_server_id = unique_snowflake()
    limit = 25
    [cursor | rest] = event_ids(limit + 3)
    {published, drafts} = Enum.split(rest, limit)

    _published =
      for event_id <- [cursor | published], do: store!(:published, discord_server_id, event_id)

    _drafts = for event_id <- drafts, do: store!(:draft, discord_server_id, event_id)
    expected = %{event_ids: Enum.reverse(published), has_older: true, has_newer: false}

    page =
      EctoEventRepository.list_page(
        DiscordServerId.new!(discord_server_id),
        @reader,
        {:newer_than, EventId.new!(cursor)},
        limit
      )

    assert summary(page) == expected
  end

  # The page reads one event more than the limit: exactly the limit leaves
  # none beyond.
  test "says no older events lie beyond a first page of exactly 25 events" do
    discord_server_id = unique_snowflake()
    limit = 25
    published = event_ids(limit)
    _published = for event_id <- published, do: store!(:published, discord_server_id, event_id)
    expected = %{event_ids: Enum.reverse(published), has_older: false, has_newer: false}

    page =
      EctoEventRepository.list_page(
        DiscordServerId.new!(discord_server_id),
        @reader,
        :first,
        limit
      )

    assert summary(page) == expected
  end

  # Newer clicked under a list whose newest event is still the newest.
  test "lists no events newer than the newest one, saying older ones lie beyond" do
    discord_server_id = unique_snowflake()
    limit = 25
    [older, newest] = event_ids(2)

    _published =
      for event_id <- [older, newest], do: store!(:published, discord_server_id, event_id)

    expected = %{event_ids: [], has_older: true, has_newer: false}

    page =
      EctoEventRepository.list_page(
        DiscordServerId.new!(discord_server_id),
        @reader,
        {:newer_than, EventId.new!(newest)},
        limit
      )

    assert summary(page) == expected
  end

  # A cursor is an EventId as a bound only: the event it names, gone or
  # one the reader may not see, is neither listed nor counted as lying
  # beyond the page. No use case deletes an event yet, so a deleted one is
  # removed here by hand, as a list already shown would still carry it.
  for {label, cursor_arrangement} <- [
        {"whose event was deleted", :deleted},
        {"whose event is a draft the reader may not see", :draft},
        {"whose event is of another Discord server", :elsewhere}
      ] do
    test "lists the older events after a cursor #{label}, revealing nothing of it" do
      discord_server_id = unique_snowflake()
      limit = 25
      [older, cursor] = event_ids(2)
      _older = store!(:published, discord_server_id, older)
      _cursor = store!(unquote(cursor_arrangement), discord_server_id, cursor)
      expected = %{event_ids: [older], has_older: false, has_newer: false}

      page =
        EctoEventRepository.list_page(
          DiscordServerId.new!(discord_server_id),
          @reader,
          {:older_than, EventId.new!(cursor)},
          limit
        )

      assert summary(page) == expected
    end

    test "lists the newer events before a cursor #{label}, revealing nothing of it" do
      discord_server_id = unique_snowflake()
      limit = 25
      [cursor, newer] = event_ids(2)
      _cursor = store!(unquote(cursor_arrangement), discord_server_id, cursor)
      _newer = store!(:published, discord_server_id, newer)
      expected = %{event_ids: [newer], has_older: false, has_newer: false}

      page =
        EctoEventRepository.list_page(
          DiscordServerId.new!(discord_server_id),
          @reader,
          {:newer_than, EventId.new!(cursor)},
          limit
        )

      assert summary(page) == expected
    end
  end

  defp summary(page),
    do: %{
      event_ids: Enum.map(page.events, & &1.id.value),
      has_older: page.has_older,
      has_newer: page.has_newer
    }

  # EventIds ordered as numbered, oldest first, under a prefix of their
  # own so no other test stores them. Events drafted one after the other
  # may share a millisecond, which orders their UUIDv7s at random, so the
  # tests that need an order give it.
  defp event_ids(count) do
    prefix = binary_part(Uniq.UUID.uuid7(), 0, 24)

    for number <- 1..count,
        do:
          (prefix <> String.pad_leading(Integer.to_string(number, 16), 12, "0"))
          |> String.downcase()
  end

  # An event of the Discord server drafted by @drafter: a draft, private
  # to them, published, deleted after its publishing, or published in
  # another Discord server.
  defp store!(:draft, discord_server_id, event_id) do
    {event, event_drafted} = draft(event_id, discord_server_id)
    :ok = EctoEventRepository.add_draft(event, request(event), [event_drafted])
    event
  end

  defp store!(:published, discord_server_id, event_id) do
    {published, event_published} = published!(event_id, discord_server_id)
    {:ok, _published} = EctoEventRepository.publish(published, [event_published])
    published
  end

  defp store!(:deleted, discord_server_id, event_id) do
    published = store!(:published, discord_server_id, event_id)

    {1, nil} =
      Repo.delete_all(from request in DraftRequestRecord, where: request.event_id == ^event_id)

    {1, nil} = Repo.delete_all(from event in EventRecord, where: event.id == ^event_id)
    published
  end

  defp store!(:elsewhere, _discord_server_id, event_id),
    do: store!(:published, unique_snowflake(), event_id)

  # The plan of `sql`, run with `params`, under a generic plan, with the
  # planner's `disabled` scans and sorts turned off, against a copy of the
  # events table: the table the tests share has whatever statistics
  # autovacuum and the tests running beside this one left, often those of
  # an empty table, on which reading the primary key costs what reading
  # the index under test does, and the tie goes either way. The copy, in
  # the test connection's own temporary schema, has the events table's
  # columns and, under the same names, its indexes, read from the catalog,
  # and holds @planned_events events over @planned_discord_servers Discord
  # servers, analyzed. No other session, autovacuum included, sees it, so
  # it plans the same on every run; it goes with the test's transaction.
  # The statement is prepared under a name of its own, which outlives the
  # transaction, so it is deallocated, and planned with no values, which a
  # generic plan never looks at.
  defp generic_plan(sql, params, disabled) do
    statement = "planned_#{System.unique_integer([:positive])}"
    copy = ~s("pg_temp"."planned_events")

    _created =
      Repo.query!(
        "CREATE TEMP TABLE planned_events (LIKE event_planning.events INCLUDING DEFAULTS)"
      )

    %{rows: index_definitions} =
      Repo.query!(
        "SELECT pg_get_indexdef(indexrelid) FROM pg_index " <>
          "WHERE indrelid = 'event_planning.events'::regclass"
      )

    for [definition] <- index_definitions do
      Repo.query!(String.replace(definition, " ON event_planning.events ", " ON #{copy} "))
    end

    _filled =
      Repo.query!(
        """
        INSERT INTO #{copy} (id, discord_server_id, status, title, description, organizer_ids,
          mode, starts_at, time_zone, duration_minutes, took_place_at, inserted_at, updated_at)
        SELECT gen_random_uuid(), (1100000000000000000 + g % $1)::text,
          (ARRAY['draft', 'gauging_interest', 'scheduled', 'took_place', 'cancelled'])[1 + g % 5],
          'Event ' || g, '', ARRAY[gen_random_uuid()], 'fixed_date',
          timestamptz '2027-01-01 00:00:00Z' + g * interval '1 hour', 'Europe/Paris', 120,
          CASE WHEN g % 5 = 3
            THEN timestamptz '2027-01-01 02:00:00Z' + g * interval '1 hour' END,
          now(), now()
        FROM generate_series(1, $2) AS g
        """,
        [@planned_discord_servers, @planned_events]
      )

    _analyzed = Repo.query!("ANALYZE #{copy}")
    for scan <- disabled, do: Repo.query!("SET LOCAL enable_#{scan} = off")
    _set = Repo.query!("SET LOCAL plan_cache_mode = force_generic_plan")
    planned_sql = String.replace(sql, ~s("event_planning"."events"), copy)
    _prepared = Repo.query!("PREPARE #{statement} AS " <> planned_sql)
    no_values = Enum.map_join(params, ", ", fn _param -> "NULL" end)
    %{rows: plan} = Repo.query!("EXPLAIN EXECUTE #{statement}(#{no_values})")
    _deallocated = Repo.query!("DEALLOCATE #{statement}")
    _dropped = Repo.query!("DROP TABLE #{copy}")
    Enum.join(List.flatten(plan), "\n")
  end

  defp received_queries do
    receive do
      {:query, sql, params} -> [{sql, params} | received_queries()]
    after
      0 -> []
    end
  end

  # A read is told apart from any other statement, as a transaction's
  # begin or commit, by its verb alone.
  defp statement({"SELECT " <> _read, _params}), do: "SELECT"
  defp statement({sql, _params}), do: sql

  defp read?(query), do: statement(query) == "SELECT"

  defp page(:first, _cursor), do: :first
  defp page(towards, cursor), do: {towards, cursor}

  @doc false
  # Forwards to the test the SQL of the queries its own process runs, not
  # those of the tests running beside it.
  def forward_own_query(_event, _measurements, %{query: sql, params: params}, test_pid)
      when test_pid == self(),
      do: send(test_pid, {:query, sql, params})

  def forward_own_query(_event, _measurements, _metadata, _test_pid), do: :ok

  # The version nibble is the first character of the third group, and the
  # RFC 9562 variant puts 8, 9, a or b first in the fourth.
  test "gives new EventIds that are distinct UUIDv7s" do
    count = 100

    ids = for _ <- 1..count, do: EctoEventRepository.next_id()

    assert {length(Enum.uniq(ids)), Enum.all?(ids, &match?(%EventId{}, &1))} == {count, true}
  end

  defp draft(event_id, discord_server_id \\ "1100000000000000001") do
    schedule = %Schedule{
      starts_at: ~U[2027-06-12 16:00:00Z],
      time_zone: TimeZone.new!("Europe/Paris"),
      duration: EventDuration.new!(180)
    }

    Event.draft(
      EventId.new!(event_id),
      DiscordServerId.new!(discord_server_id),
      @drafter,
      Title.new!("Picnic by the lake"),
      Description.new!("Bring something to share."),
      :fixed_date,
      schedule,
      nil
    )
  end

  # A draft added, then published in @forum_channel_id, as the use case
  # hands it to the repository: not stored as published yet.
  defp published!(event_id, discord_server_id \\ "1100000000000000001") do
    {event, event_drafted} = draft(event_id, discord_server_id)
    :ok = EctoEventRepository.add_draft(event, request(event), [event_drafted])
    {:ok, published, event_published} = Event.publish(event, @forum_channel_id, @now)
    {published, event_published}
  end

  # The write that commits between another one's read of `event` and its
  # store, and the event as it then stands.
  defp compete!(:set_date, event) do
    other_schedule = %{@set_schedule | duration: EventDuration.new!(60)}
    {:ok, scheduled, event_scheduled} = Event.set_date(event, other_schedule, @drafter)
    {:ok, stored} = EctoEventRepository.set_date(scheduled, nil, event_scheduled)
    stored
  end

  defp compete!(:cancel, event) do
    {:ok, cancelled, event_cancelled} = Event.cancel(event, @drafter)

    {:ok, stored} =
      EctoEventRepository.cancel(cancelled, nil, event_cancelled, only_while_draft: false)

    stored
  end

  # The write that commits between a reschedule's read of `event`, with
  # `going` Going and `interested` Interested, and its store, and the
  # event and its roster as they then stand.
  defp compete_reschedule!(:cancel, event, going, interested) do
    %{
      event: compete!(:cancel, event),
      roster: [{going, :going}, {interested, :interested}]
    }
  end

  defp compete_reschedule!(:reschedule, event, going, interested) do
    other_schedule = %{@set_schedule | duration: EventDuration.new!(60)}
    {:ok, rescheduled, recorded} = Event.reschedule(event, other_schedule, @drafter, [going])

    {:ok, stored} =
      EctoEventRepository.reschedule(
        rescheduled,
        event.schedule,
        [going],
        turned_back(event, [going]),
        recorded
      )

    %{event: stored, roster: [{going, :interested}, {interested, :interested}]}
  end

  defp compete_reschedule!(:going, event, going, interested) do
    going!(event, [interested])
    %{event: event, roster: [{going, :going}, {interested, :going}]}
  end

  defp compete_reschedule!(:interested, event, going, interested) do
    {:ok, participation} = EctoParticipationRepository.fetch(event.id, going)
    {:ok, back, recorded} = Participation.declare_interest(event, going, participation)
    :ok = EctoParticipationRepository.update(back, :going, recorded)
    %{event: event, roster: [{going, :interested}, {interested, :interested}]}
  end

  # A published fixed date, as stored: it is scheduled.
  defp scheduled!(event_id) do
    {published, event_published} = published!(event_id)
    {:ok, stored} = EctoEventRepository.publish(published, [event_published])
    stored
  end

  # The participations Going of `person_ids` in `event`, as a reschedule
  # turns them back.
  defp turned_back(event, person_ids) do
    for person_id <- person_ids do
      {:ok, interested} =
        Participation.back_to_interested(%Participation{
          event_id: event.id,
          person_id: person_id,
          status: :going
        })

      interested
    end
  end

  defp person_id, do: PersonId.new!(Uniq.UUID.uuid7())

  # Each Person declares interest in `event`, in order, as the use case
  # stores it.
  defp interested!(event, person_ids) do
    for person_id <- person_ids do
      {:ok, participation, recorded} = Participation.declare_interest(event, person_id, nil)
      :ok = EctoParticipationRepository.add(participation, recorded)
    end
  end

  # Each participant Interested in `event` confirms they are Going.
  defp going!(event, person_ids) do
    for person_id <- person_ids do
      {:ok, interested} = EctoParticipationRepository.fetch(event.id, person_id)
      {:ok, going, recorded} = Participation.confirm_attendance(event, person_id, interested)
      :ok = EctoParticipationRepository.update(going, :interested, recorded)
    end
  end

  # The roster of the event as stored, in its order, with each status.
  defp roster(event_id) do
    for participation <- EctoParticipationRepository.roster(EventId.new!(event_id)),
        do: {participation.person_id, participation.status}
  end

  # A call for interest with a tentative date, stored as published: it
  # gauges interest.
  defp gauging_interest!(event_id) do
    {drafted, event_drafted} = draft(event_id)
    call_for_interest = %{drafted | mode: :call_for_interest}
    :ok = EctoEventRepository.add_draft(call_for_interest, request(drafted), [event_drafted])
    {:ok, published, event_published} = Event.publish(call_for_interest, @forum_channel_id, @now)
    {:ok, _published} = EctoEventRepository.publish(published, [event_published])
    published
  end

  # A published event, stored as published, then marked as took place
  # once its end passed, as the scheduler stores it.
  defp took_place!(event_id, marked_at \\ nil) do
    {published, event_published} = published!(event_id)
    {:ok, _published} = EctoEventRepository.publish(published, [event_published])
    after_its_end = marked_at || DateTime.add(Schedule.ends_at(published.schedule), 1, :second)
    {:ok, took_place, recorded} = Event.mark_took_place(published, after_its_end)
    :ok = EctoEventRepository.mark_took_place(took_place, recorded)
    took_place
  end

  # An instant the archiving delay of `took_place` has passed at.
  defp archived_at(took_place),
    do: DateTime.add(took_place.took_place_at, @archiving_delay + 1_000, :millisecond)

  defp done!(event_id, marked_at, now, archiving_delay) do
    took_place = took_place!(event_id, marked_at)
    {:ok, done, recorded} = Event.archive(took_place, now, archiving_delay)
    :ok = EctoEventRepository.archive(done, recorded)
    done
  end

  # The request that drafted `event`, as the use case keeps it: by default
  # under a key of its own.
  defp request(%Event{} = event, idempotency_key \\ new_idempotency_key()) do
    %DraftRequest{
      acting_person_id: @drafter,
      idempotency_key: idempotency_key,
      event_id: event.id,
      discord_server_id: event.discord_server_id.value,
      title: event.title.value,
      description: event.description.value,
      mode: Atom.to_string(event.mode),
      starts_at: event.schedule.starts_at,
      time_zone: event.schedule.time_zone.name,
      duration_minutes: event.schedule.duration.minutes,
      drafted_again_from: nil
    }
  end

  # The key of a Discord interaction no other test drafts with.
  defp new_idempotency_key,
    do: IdempotencyKey.new!("discord-interaction:" <> unique_snowflake())

  # A place Place keeps, from text of Unicode's whitespace mixed with
  # letters, a combining mark (U+0301), a prepended mark (U+0600), a zero
  # width joiner and characters that look blank but are no whitespace
  # (U+180E, U+200B, U+FEFF).
  defp kept_place do
    unicode_whitespace = [
      0x9..0xD,
      0x20,
      0x85,
      0xA0,
      0x1680,
      0x2000..0x200A,
      0x2028,
      0x2029,
      0x202F,
      0x205F,
      0x3000
    ]

    others = [?a..?z, ?é, 0x301, 0x600, 0x200D, 0x180E, 0x200B, 0xFEFF]

    string(unicode_whitespace ++ others, min_length: 1, max_length: 12)
    |> map(&Place.new/1)
    |> filter(&match?({:ok, %Place{}}, &1))
    |> map(fn {:ok, place} -> place end)
  end
end
