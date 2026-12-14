defmodule Server.EventPlanning.Domain.EventTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Server.EventPlanning.Domain.ChannelId
  alias Server.EventPlanning.Domain.DateOption
  alias Server.EventPlanning.Domain.DateOptionId
  alias Server.EventPlanning.Domain.DatePoll
  alias Server.EventPlanning.Domain.DatePollId
  alias Server.EventPlanning.Domain.DatePollOpened
  alias Server.EventPlanning.Domain.Description
  alias Server.EventPlanning.Domain.DiscordServerId
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventArchived
  alias Server.EventPlanning.Domain.EventCancelled
  alias Server.EventPlanning.Domain.EventDrafted
  alias Server.EventPlanning.Domain.EventDuration
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.EventPublished
  alias Server.EventPlanning.Domain.EventRescheduled
  alias Server.EventPlanning.Domain.EventScheduled
  alias Server.EventPlanning.Domain.EventTookPlace
  alias Server.EventPlanning.Domain.ForumPostReference
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.Place
  alias Server.EventPlanning.Domain.PlaceSet
  alias Server.EventPlanning.Domain.RosterChanged
  alias Server.EventPlanning.Domain.Schedule
  alias Server.EventPlanning.Domain.TimeZone
  alias Server.EventPlanning.Domain.Title

  @event_id EventId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c")
  @drafter PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b")
  @discord_server_id DiscordServerId.new!("1100000000000000001")
  @title Title.new!("Picnic by the lake")
  @description Description.new!("Bring something to share.")
  @schedule %Schedule{
    starts_at: ~U[2027-06-12 16:00:00Z],
    time_zone: TimeZone.new!("Europe/Paris"),
    duration: EventDuration.new!(180)
  }
  @now ~U[2026-12-06 12:00:00Z]
  @forum_channel_id ChannelId.new!("1578694137836732401")
  @seconds_in_a_day 86_400
  @seconds_in_two_minutes 120
  # How long an event stays Took place before it is archived.
  @archiving_delay :timer.hours(48)
  @took_place_at ~U[2027-06-12 19:00:01Z]
  # What the property's model knows of a fresh draft.
  @drafted_model %{
    published?: false,
    cancelled?: false,
    took_place?: false,
    took_place_at: nil,
    done?: false,
    first_post: nil
  }

  test "drafts an event as a draft whose one organizer is the Person who drafted it" do
    expected_event = %Event{
      id: @event_id,
      discord_server_id: @discord_server_id,
      status: :draft,
      title: @title,
      description: @description,
      mode: :fixed_date,
      schedule: @schedule,
      organizer_ids: [@drafter]
    }

    {event, _event_drafted} = draft()

    assert event == expected_event
  end

  # Drafting again from a draft carries its place over to the new draft,
  # which is drafted with it: nothing sets it there afterwards.
  test "drafts an event with the place it is drafted with" do
    place = Place.new!("The boathouse, north shore")

    {event, _event_drafted} =
      Event.draft(
        @event_id,
        @discord_server_id,
        @drafter,
        @title,
        @description,
        :fixed_date,
        @schedule,
        place
      )

    assert event.place == place
  end

  test "records that the event was drafted, naming it by its ID and its mode" do
    expected_event_drafted = %EventDrafted{event_id: @event_id, mode: :fixed_date}

    {_event, event_drafted} = draft()

    assert event_drafted == expected_event_drafted
  end

  test "shows a draft to its organizer" do
    {event, _event_drafted} = draft()

    assert Event.visible_to?(event, @drafter)
  end

  test "hides a draft from a Person who does not organize it" do
    other_person = PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d")

    {event, _event_drafted} = draft()

    refute Event.visible_to?(event, other_person)
  end

  # Such as the bot's domain event handlers, which act for nobody.
  test "hides a draft from a reader acting for no Person" do
    {event, _event_drafted} = draft()

    refute Event.visible_to?(event, nil)
  end

  # A draft cancelled before it was published was never public: it stays
  # private to its organizers, as a draft is.
  for {label, reader} <- [
        {"a Person who does not organize it",
         PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d")},
        {"a reader acting for no Person", nil}
      ] do
    test "hides a draft cancelled before it was published from #{label}" do
      reader = unquote(Macro.escape(reader))
      {draft, _event_drafted} = draft()
      {:ok, cancelled, _event_cancelled} = Event.cancel(draft, @drafter)

      refute Event.visible_to?(cancelled, reader)
    end
  end

  test "shows a draft cancelled before it was published to its organizer" do
    {draft, _event_drafted} = draft()
    {:ok, cancelled, _event_cancelled} = Event.cancel(draft, @drafter)

    assert Event.visible_to?(cancelled, @drafter)
  end

  for {label, reader} <- [
        {"a Person who does not organize it",
         PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d")},
        {"a reader acting for no Person", nil}
      ] do
    test "shows a published event to #{label}" do
      reader = unquote(Macro.escape(reader))
      forum_channel_id = ChannelId.new!("1578694137836732426")
      {draft, _event_drafted} = draft()
      {:ok, published, _event_published} = Event.publish(draft, forum_channel_id, @now)

      assert Event.visible_to?(published, reader)
    end
  end

  # The forum is fixed at publish: a later /setup that replaces the
  # Discord server's forum channel must not move a published event.
  test "publishes a draft with a schedule as scheduled, in the forum given, with no post yet" do
    forum_channel_id = ChannelId.new!("1578694137836732426")
    expected_forum_post = %ForumPostReference{forum_channel_id: forum_channel_id, post_id: nil}
    {event, _event_drafted} = draft()

    {:ok, published, _event_published} = Event.publish(event, forum_channel_id, @now)

    assert {published.status, published.forum_post} == {:scheduled, expected_forum_post}
  end

  test "records that the event was published, naming it by its ID" do
    forum_channel_id = ChannelId.new!("1578694137836732426")
    expected_event_published = %EventPublished{event_id: @event_id}
    {event, _event_drafted} = draft()

    {:ok, _published, event_published} = Event.publish(event, forum_channel_id, @now)

    assert event_published == expected_event_published
  end

  # A call for interest with no date yet, which the lifecycle publishes as
  # gauging interest, has no start to pass, however late it is published.
  test "publishes a draft with no schedule as gauging interest, however late" do
    forum_channel_id = ChannelId.new!("1578694137836732426")
    long_after_any_start = ~U[2999-01-01 00:00:00Z]
    expected_status = :gauging_interest
    {event, _event_drafted} = draft()
    unscheduled = %{event | mode: :call_for_interest, schedule: nil}

    {:ok, published, _event_published} =
      Event.publish(unscheduled, forum_channel_id, long_after_any_start)

    assert published.status == expected_status
  end

  # Publishing goes by the mode, not by the start: a call for interest's
  # date is tentative until it is fixed for good.
  test "publishes a call for interest with a tentative date as gauging interest" do
    forum_channel_id = ChannelId.new!("1578694137836732426")
    expected_status = :gauging_interest
    {event, _event_drafted} = draft(:call_for_interest)

    {:ok, published, _event_published} = Event.publish(event, forum_channel_id, @now)

    assert published.status == expected_status
  end

  # A draft drafted for next week and published two weeks later: the
  # forum would show a moment already gone as scheduled.
  test "refuses to publish a draft whose start has passed" do
    forum_channel_id = ChannelId.new!("1578694137836732426")
    a_minute_after_start = ~U[2027-06-12 16:01:00Z]
    {event, _event_drafted} = draft()

    assert Event.publish(event, forum_channel_id, a_minute_after_start) ==
             {:error, :start_passed}
  end

  # A tentative start passes like any other: the forum never shows a moment
  # already gone.
  test "refuses to publish a call for interest whose tentative start has passed" do
    forum_channel_id = ChannelId.new!("1578694137836732426")
    a_minute_after_start = ~U[2027-06-12 16:01:00Z]
    {event, _event_drafted} = draft(:call_for_interest)

    assert Event.publish(event, forum_channel_id, a_minute_after_start) ==
             {:error, :start_passed}
  end

  # A start is a whole minute, the current instant is not: the start's
  # minute passing is not what counts, its instant is.
  test "refuses to publish a draft a second after its start" do
    forum_channel_id = ChannelId.new!("1578694137836732426")
    a_second_after_start = ~U[2027-06-12 16:00:01Z]
    {event, _event_drafted} = draft()

    assert Event.publish(event, forum_channel_id, a_second_after_start) ==
             {:error, :start_passed}
  end

  # The rule drafting follows: a start at this very instant has not passed.
  test "publishes a draft that starts at this very instant" do
    forum_channel_id = ChannelId.new!("1578694137836732426")
    start = ~U[2027-06-12 16:00:00Z]
    {event, _event_drafted} = draft()

    {:ok, published, _event_published} = Event.publish(event, forum_channel_id, start)

    assert published.status == :scheduled
  end

  # Already published (a second click, two clicks racing), or cancelled.
  for status <- [:scheduled, :gauging_interest, :cancelled] do
    test "refuses to publish an event that is #{status}, not a draft" do
      forum_channel_id = ChannelId.new!("1578694137836732426")
      {event, _event_drafted} = draft()
      not_a_draft = %{event | status: unquote(status)}

      assert Event.publish(not_a_draft, forum_channel_id, @now) == {:error, :not_a_draft}
    end
  end

  # Being Discord server admin of the event's Discord server gives no
  # organizer right: such a Person organizes the event only if they
  # drafted it or were named co-organizer, like anyone else.
  for {label, person_id, expected} <- [
        {"the organizer who drafted it", "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b", true},
        {"a co-organizer", "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5e", true},
        {"a Person who does not organize it", "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d", false}
      ] do
    test "says whether #{label} is one of the event's organizers" do
      person_id = PersonId.new!(unquote(person_id))
      co_organizer = PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5e")
      {event, _event_drafted} = draft()
      organized_by_two = %{event | organizer_ids: [@drafter, co_organizer]}

      assert Event.organizer?(organized_by_two, person_id) == unquote(expected)
    end
  end

  test "records the post of a published event that has none yet" do
    forum_channel_id = ChannelId.new!("1578694137836732426")
    post_id = ChannelId.new!("1578694137836732500")

    expected_forum_post = %ForumPostReference{
      forum_channel_id: forum_channel_id,
      post_id: post_id
    }

    {:ok, published, _event_published} =
      draft() |> elem(0) |> Event.publish(forum_channel_id, @now)

    {:ok, recorded} = Event.record_forum_post(published, post_id)

    assert recorded.forum_post == expected_forum_post
  end

  # The bot retries a record it did not hear the answer to: the post
  # already recorded is the same, so nothing changes.
  test "keeps the event as it is when the post it records is the one already recorded" do
    forum_channel_id = ChannelId.new!("1578694137836732426")
    post_id = ChannelId.new!("1578694137836732500")

    {:ok, published, _event_published} =
      draft() |> elem(0) |> Event.publish(forum_channel_id, @now)

    {:ok, recorded} = Event.record_forum_post(published, post_id)

    assert Event.record_forum_post(recorded, post_id) == {:ok, recorded}
  end

  # First writer wins: two bots that each created a post during an
  # overlapping deploy both try to record theirs.
  test "refuses to record another post once one is recorded" do
    forum_channel_id = ChannelId.new!("1578694137836732426")
    post_id = ChannelId.new!("1578694137836732500")
    other_post_id = ChannelId.new!("1578694137836732501")

    {:ok, published, _event_published} =
      draft() |> elem(0) |> Event.publish(forum_channel_id, @now)

    {:ok, recorded} = Event.record_forum_post(published, post_id)

    assert Event.record_forum_post(recorded, other_post_id) == {:error, :another_post_recorded}
  end

  # A draft has no forum channel yet, so no post.
  test "refuses to record a post for a draft" do
    post_id = ChannelId.new!("1578694137836732500")
    {event, _event_drafted} = draft()

    assert Event.record_forum_post(event, post_id) == {:error, :not_published}
  end

  # Cancelled is reachable from any status before Took place.
  for status <- [:draft, :gauging_interest, :picking_a_date, :scheduled] do
    test "cancels an event that is #{status}, for one of its organizers" do
      {event, _event_drafted} = draft()
      before_it_took_place = %{event | status: unquote(status)}

      {:ok, cancelled, _recorded} = Event.cancel(before_it_took_place, @drafter)

      assert cancelled.status == :cancelled
    end
  end

  test "records that the event was cancelled, naming it and the organizer who cancelled it" do
    expected_recorded = [%EventCancelled{event_id: @event_id, person_id: @drafter}]
    {event, _event_drafted} = draft()

    {:ok, _cancelled, recorded} = Event.cancel(event, @drafter)

    assert recorded == expected_recorded
  end

  # Being Discord server admin of its Discord server makes nobody an
  # organizer: only the event's organizers cancel it.
  test "refuses to cancel an event for a Person who does not organize it" do
    other_person = PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d")
    {event, _event_drafted} = draft()
    scheduled = %{event | status: :scheduled}

    assert Event.cancel(scheduled, other_person) == {:error, :not_an_organizer}
  end

  for status <- [:took_place, :settling_up, :done] do
    test "refuses to cancel an event that is #{status}, which already took place" do
      {event, _event_drafted} = draft()
      took_place = %{event | status: unquote(status)}

      assert Event.cancel(took_place, @drafter) == {:error, :already_took_place}
    end
  end

  # A draft's organizer consented to cancel it while it was private: once
  # published since, cancelling it would be public, which they never
  # agreed to.
  for status <- [:gauging_interest, :picking_a_date, :scheduled] do
    test "refuses a cancel given only while a draft once the event is #{status}" do
      {event, _event_drafted} = draft()
      published = %{event | status: unquote(status)}

      assert Event.cancel(published, @drafter, only_while_draft: true) ==
               {:error, :no_longer_a_draft}
    end
  end

  test "cancels a draft for one of its organizers when the cancel is given only while a draft" do
    {draft, _event_drafted} = draft()

    {:ok, cancelled, _recorded} = Event.cancel(draft, @drafter, only_while_draft: true)

    assert cancelled.status == :cancelled
  end

  # A retried click on a draft's confirmation, or another organizer's
  # cancel first: the event is off already, whatever it was when asked.
  test "answers a cancel given only while a draft of an event cancelled already with it as it is, recording nothing" do
    {event, _event_drafted} = draft()
    cancelled = %{event | status: :cancelled}

    assert Event.cancel(cancelled, @drafter, only_while_draft: true) == {:ok, cancelled, []}
  end

  # A retried click, or two clicks racing: the event is off already.
  test "answers a cancel of an event cancelled already with the event as it is, recording nothing" do
    {event, _event_drafted} = draft()
    cancelled = %{event | status: :cancelled}

    assert Event.cancel(cancelled, @drafter) == {:ok, cancelled, []}
  end

  # The place can be set, or changed, while the event has not taken place
  # and is not off: a draft included, which has no post yet.
  for status <- [:draft, :gauging_interest, :picking_a_date, :scheduled] do
    test "sets the place of an event that is #{status}, for one of its organizers, recording PlaceSet" do
      place = Place.new!("The lakeside pavilion")
      {event, _event_drafted} = draft()
      before_it_took_place = %{event | status: unquote(status)}
      expected_recorded = [%PlaceSet{event_id: @event_id, person_id: @drafter, place: place}]

      {:ok, with_place, recorded} = Event.set_place(before_it_took_place, place, @drafter)

      assert {with_place.place, recorded} == {place, expected_recorded}
    end
  end

  # Being Discord server admin of its Discord server makes nobody an
  # organizer: only the event's organizers set its place.
  test "refuses to set the place of an event for a Person who does not organize it" do
    other_person = PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d")
    place = Place.new!("The lakeside pavilion")
    {event, _event_drafted} = draft()
    scheduled = %{event | status: :scheduled}

    assert Event.set_place(scheduled, place, other_person) == {:error, :not_an_organizer}
  end

  # Where it took place no longer helps anyone get there.
  for status <- [:took_place, :settling_up, :done] do
    test "refuses to set the place of an event that is #{status}, which already took place" do
      place = Place.new!("The lakeside pavilion")
      {event, _event_drafted} = draft()
      took_place = %{event | status: unquote(status)}

      assert Event.set_place(took_place, place, @drafter) == {:error, :already_took_place}
    end
  end

  # A cancelled event is off: nobody needs to know where any more.
  test "refuses to set the place of a cancelled event" do
    place = Place.new!("The lakeside pavilion")
    {event, _event_drafted} = draft()
    cancelled = %{event | status: :cancelled}

    assert Event.set_place(cancelled, place, @drafter) == {:error, :already_cancelled}
  end

  # A retried submission, or the same place typed again, changes nothing:
  # PlaceSet is recorded exactly when the place changes, none to none
  # included, and the event keeps the place set last. Places drawn from a
  # few, so the same one often comes twice in a row.
  property "records PlaceSet exactly when the place changes, keeping the place set last" do
    places =
      member_of([
        nil,
        Place.new!("The lakeside pavilion"),
        Place.new!("Room 12"),
        Place.new!("Online")
      ])

    check all set_places <- list_of(places, max_length: 8) do
      {event, _event_drafted} = draft()

      final =
        Enum.reduce(set_places, event, fn place, event ->
          expected_recorded =
            if place == event.place,
              do: [],
              else: [%PlaceSet{event_id: @event_id, person_id: @drafter, place: place}]

          {:ok, changed, recorded} = Event.set_place(event, place, @drafter)

          assert recorded == expected_recorded
          changed
        end)

      assert final.place == List.last(set_places, nil)
    end
  end

  # Setting a date fixes it for good: the event leaves the call for
  # interest (or the date poll, once it exists) and is scheduled with the
  # date set, whatever tentative date it had.
  for status <- [:gauging_interest, :picking_a_date] do
    test "sets the date of an event that is #{status}, for one of its organizers, making it scheduled and recording EventScheduled" do
      set_schedule = %Schedule{
        starts_at: ~U[2027-07-03 17:30:00Z],
        time_zone: TimeZone.new!("Europe/Paris"),
        duration: EventDuration.new!(240)
      }

      {event, _event_drafted} = draft(:call_for_interest)
      before_its_date = %{event | status: unquote(status)}

      expected_recorded = [
        %EventScheduled{event_id: @event_id, person_id: @drafter, schedule: set_schedule}
      ]

      {:ok, scheduled, recorded} = Event.set_date(before_its_date, set_schedule, @drafter)

      assert {scheduled.status, scheduled.schedule, recorded} ==
               {:scheduled, set_schedule, expected_recorded}
    end
  end

  # Being Discord server admin of its Discord server makes nobody an
  # organizer: only the event's organizers set its date.
  test "refuses to set the date of an event for a Person who does not organize it" do
    other_person = PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d")
    {event, _event_drafted} = draft(:call_for_interest)
    gauging_interest = %{event | status: :gauging_interest}

    assert Event.set_date(gauging_interest, @schedule, other_person) ==
             {:error, :not_an_organizer}
  end

  # Only a published event whose date is not fixed yet takes one: a draft
  # gets its date by being drafted with it, a scheduled event has one
  # (moving it is a reschedule), and one past Took place or off needs none.
  for {status, reason} <- [
        draft: :not_published,
        scheduled: :already_scheduled,
        took_place: :already_took_place,
        settling_up: :already_took_place,
        done: :already_took_place,
        cancelled: :already_cancelled
      ] do
    test "refuses to set the date of an event that is #{status} as #{reason}, recording nothing" do
      {event, _event_drafted} = draft(:call_for_interest)
      not_taking_a_date = %{event | status: unquote(status)}

      assert Event.set_date(not_taking_a_date, @schedule, @drafter) ==
               {:error, unquote(reason)}
    end
  end

  # Opening a poll makes the event pick a date and clears its tentative
  # date: while it picks a date it has no schedule, the poll's options
  # being its candidate starts.
  test "opens a date poll on an event gauging interest for one of its organizers, which picks a date with no schedule, recording DatePollOpened" do
    {event, _event_drafted} = draft(:call_for_interest)
    gauging_interest = %{event | status: :gauging_interest}
    poll = date_poll()

    expected_recorded = [
      %DatePollOpened{event_id: @event_id, date_poll_id: poll.id, person_id: @drafter}
    ]

    {:ok, picking, recorded} = Event.open_date_poll(gauging_interest, poll, @drafter, nil)

    assert {picking.status, picking.schedule, Event.tentative_date?(picking), recorded} ==
             {:picking_a_date, nil, false, expected_recorded}
  end

  # Being Discord server admin of its Discord server makes nobody an
  # organizer: only the event's organizers open a poll.
  test "refuses to open a date poll for a Person who does not organize the event" do
    other_person = PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d")
    {event, _event_drafted} = draft(:call_for_interest)
    gauging_interest = %{event | status: :gauging_interest}

    assert Event.open_date_poll(gauging_interest, date_poll(), other_person, nil) ==
             {:error, :not_an_organizer}
  end

  # A poll is opened on a published event whose date is not fixed yet: a
  # draft takes none until it is published, a scheduled event has its
  # date, and one past Took place or off needs none.
  for {status, reason} <- [
        draft: :not_published,
        scheduled: :already_scheduled,
        took_place: :already_took_place,
        settling_up: :already_took_place,
        done: :already_took_place,
        cancelled: :already_cancelled
      ] do
    test "refuses to open a date poll on an event that is #{status} as #{reason}, recording nothing" do
      {event, _event_drafted} = draft(:call_for_interest)
      not_taking_a_poll = %{event | status: unquote(status)}

      assert Event.open_date_poll(not_taking_a_poll, date_poll(), @drafter, nil) ==
               {:error, unquote(reason)}
    end
  end

  # An event has one open poll at most: its organizers close the current
  # one before they open another, which then replaces it.
  for {label, current_status, outcome} <- [
        {"is still open", :open, {:error, :poll_already_open}},
        {"is closed", :closed, :opened}
      ] do
    test "an event picking a date whose current poll #{label} answers another poll #{inspect(outcome)}" do
      {event, _event_drafted} = draft(:call_for_interest)
      picking_a_date = %{event | status: :picking_a_date, schedule: nil}
      current = %{date_poll() | status: unquote(current_status)}
      another = %{date_poll() | id: DatePollId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a09")}

      result =
        case Event.open_date_poll(picking_a_date, another, @drafter, current) do
          {:ok, %Event{status: :picking_a_date}, [%DatePollOpened{}]} -> :opened
          refused -> refused
        end

      assert result == unquote(Macro.escape(outcome))
    end
  end

  # A call for interest's date is the organizers' guess so far, until one
  # of them sets the date, which fixes it for good; a fixed date is fixed
  # from the start, and an event with no date has nothing to mark.
  for {label, kind, tentative?} <- [
        {"a call for interest drafted with a date", :call_for_interest_with_a_date, true},
        {"a call for interest whose date was set", :call_for_interest_dated, false},
        {"a call for interest with no date", :call_for_interest_with_no_date, false},
        {"a fixed date", :fixed_date, false}
      ] do
    test "says whether the date of #{label} is tentative" do
      assert Event.tentative_date?(event_of_kind(unquote(kind))) == unquote(tentative?)
    end
  end

  # A call for interest, published, then its date set, cancelled or set
  # again, in any order: its date is fixed once, recording one
  # EventScheduled at most, and only while it gauges interest; it stays
  # tentative until then, and fixed from then on, whatever comes after.
  property "fixes a call for interest's date at most once, tentative until then, whatever is asked" do
    command = member_of([{:publish_call}, {:set_date}, {:cancel}])

    check all commands <- list_of(command, max_length: 8) do
      {event, _event_drafted} = draft(:call_for_interest)

      {final, {_status, date_set?}} =
        Enum.reduce(commands, {event, {:draft, false}}, fn command, {event, model} ->
          {expected_outcome, model} = date_model(model, command)
          result = apply_date_command(event, command)

          assert outcome(result) == expected_outcome
          {changed(event, result), model}
        end)

      assert {final.date_set, Event.tentative_date?(final)} == {date_set?, not date_set?}
    end
  end

  # A scheduled event's date moves by a reschedule: the domain event keeps
  # the date it had, and nobody was Going, so no confirmation is cleared.
  test "reschedules a scheduled event for one of its organizers, recording EventRescheduled with the date it had" do
    new_schedule = %Schedule{
      starts_at: ~U[2027-07-10 17:30:00Z],
      time_zone: TimeZone.new!("Europe/Lisbon"),
      duration: EventDuration.new!(120)
    }

    scheduled = event_of_kind(:fixed_date_published)

    expected_recorded = [
      %EventRescheduled{
        event_id: @event_id,
        person_id: @drafter,
        schedule: new_schedule,
        previous_schedule: @schedule,
        going_cleared_person_ids: []
      }
    ]

    {:ok, rescheduled, recorded} = Event.reschedule(scheduled, new_schedule, @drafter, [])

    assert {rescheduled.status, rescheduled.schedule, recorded} ==
             {:scheduled, new_schedule, expected_recorded}
  end

  # A confirmation was for the old date: every participant Going is
  # Interested again, so the roster changes, and the domain event keeps
  # who had confirmed.
  test "reschedules an event with participants Going, recording who was Going, then RosterChanged" do
    new_schedule = %Schedule{
      starts_at: ~U[2027-07-10 17:30:00Z],
      time_zone: TimeZone.new!("Europe/Paris"),
      duration: EventDuration.new!(180)
    }

    going = [
      PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"),
      PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5e")
    ]

    expected_recorded = [
      %EventRescheduled{
        event_id: @event_id,
        person_id: @drafter,
        schedule: new_schedule,
        previous_schedule: @schedule,
        going_cleared_person_ids: going
      },
      %RosterChanged{event_id: @event_id}
    ]

    {:ok, _rescheduled, recorded} =
      Event.reschedule(event_of_kind(:fixed_date_published), new_schedule, @drafter, going)

    assert recorded == expected_recorded
  end

  # A change of time zone alone keeps the moment people confirmed for, the
  # same start instant for as long: the zone is stored, and the domain
  # event keeps the schedule it replaced, but no confirmation is cleared,
  # so the roster does not change.
  test "reschedules an event to another time zone alone, at the same instant for as long, clearing nobody Going and recording no RosterChanged" do
    same_moment_elsewhere = %{@schedule | time_zone: TimeZone.new!("Europe/Berlin")}
    going = [PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d")]

    expected_recorded = [
      %EventRescheduled{
        event_id: @event_id,
        person_id: @drafter,
        schedule: same_moment_elsewhere,
        previous_schedule: @schedule,
        going_cleared_person_ids: []
      }
    ]

    {:ok, rescheduled, recorded} =
      Event.reschedule(
        event_of_kind(:fixed_date_published),
        same_moment_elsewhere,
        @drafter,
        going
      )

    assert {rescheduled.schedule, recorded} == {same_moment_elsewhere, expected_recorded}
  end

  # Being Discord server admin of its Discord server makes nobody an
  # organizer: only the event's organizers move its date.
  test "refuses to reschedule an event for a Person who does not organize it" do
    other_person = PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d")

    assert Event.reschedule(event_of_kind(:fixed_date_published), @schedule, other_person, []) ==
             {:error, :not_an_organizer}
  end

  # Only a scheduled event has a date to move: one gauging interest or
  # picking a date gets its date by Set date, a draft by being drafted
  # with it, and one past Took place or off needs none.
  for {status, reason} <- [
        draft: :not_published,
        gauging_interest: :not_scheduled,
        picking_a_date: :not_scheduled,
        took_place: :already_took_place,
        settling_up: :already_took_place,
        done: :already_took_place,
        cancelled: :already_cancelled
      ] do
    test "refuses to reschedule an event that is #{status} as #{reason}, recording nothing" do
      not_scheduled = %{event_of_kind(:fixed_date_published) | status: unquote(status)}

      assert Event.reschedule(not_scheduled, @schedule, @drafter, []) == {:error, unquote(reason)}
    end
  end

  # A retried submission, or the date typed again, moves nothing: those
  # Going stay Going, since their confirmation is for that date.
  test "answers an event rescheduled to the date it has as it is, recording nothing and clearing nobody" do
    scheduled = event_of_kind(:fixed_date_published)
    going = [PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d")]

    assert Event.reschedule(scheduled, @schedule, @drafter, going) == {:ok, scheduled, []}
  end

  # Reschedules to dates drawn from a few, so the same one often comes
  # twice in a row: EventRescheduled is recorded exactly when the date
  # moves, naming the date it had, and the event keeps the date set last.
  property "records EventRescheduled exactly when the date moves, from the date it had, keeping the date set last" do
    schedules =
      member_of([
        @schedule,
        %{@schedule | starts_at: ~U[2027-07-10 16:00:00Z]},
        %{@schedule | time_zone: TimeZone.new!("Europe/Lisbon")},
        %{@schedule | duration: EventDuration.new!(60)}
      ])

    check all new_schedules <- list_of(schedules, max_length: 8) do
      final =
        Enum.reduce(new_schedules, event_of_kind(:fixed_date_published), fn schedule, event ->
          expected_recorded =
            if schedule == event.schedule,
              do: [],
              else: [
                %EventRescheduled{
                  event_id: @event_id,
                  person_id: @drafter,
                  schedule: schedule,
                  previous_schedule: event.schedule,
                  going_cleared_person_ids: []
                }
              ]

          {:ok, changed, recorded} = Event.reschedule(event, schedule, @drafter, [])

          assert recorded == expected_recorded
          changed
        end)

      assert final.schedule == List.last(new_schedules, @schedule)
    end
  end

  # A button with no number was drawn by a bot that drew none, for the
  # date publishing set: once a date set or a reschedule changed it, the
  # bot that drew the post again numbered its buttons, so a button with
  # none was drawn for an older date.
  test "refuses an answer from a button with no number once the date changed since publishing" do
    rescheduled_version = 5

    event = %{
      event_of_kind(:fixed_date_published)
      | schedule_event_version: rescheduled_version,
        date_changed_since_publishing: true
    }

    assert Event.answers_current_date(event, nil) == {:error, :date_changed}
  end

  # The follow-ups it unlocks, remaining expenses, make sense once it is
  # over: its end, the start plus the duration, has passed.
  test "marks a scheduled event as took place once its end has passed" do
    {event, _event_drafted} = draft()
    scheduled = %{event | status: :scheduled}
    after_its_end = DateTime.add(Schedule.ends_at(@schedule), 1, :second)

    {:ok, took_place, _recorded} = Event.mark_took_place(scheduled, after_its_end)

    assert took_place.status == :took_place
  end

  test "records that the event took place, naming it by its ID" do
    expected_recorded = [%EventTookPlace{event_id: @event_id}]
    {event, _event_drafted} = draft()
    scheduled = %{event | status: :scheduled}
    after_its_end = DateTime.add(Schedule.ends_at(@schedule), 1, :second)

    {:ok, _took_place, recorded} = Event.mark_took_place(scheduled, after_its_end)

    assert recorded == expected_recorded
  end

  # Its archiving delay runs from the instant it was marked, not from its
  # end: an event whose end passed while the server was down is marked
  # late, and still gets the whole delay for its remaining expenses.
  test "records the instant it was marked as took place" do
    {event, _event_drafted} = draft()
    scheduled = %{event | status: :scheduled}
    marked_at = DateTime.add(Schedule.ends_at(@schedule), 3, :hour)

    {:ok, took_place, _recorded} = Event.mark_took_place(scheduled, marked_at)

    assert took_place.took_place_at == marked_at
  end

  # An event under way has not taken place yet. An end at the current
  # instant has not passed, as a start at it has not.
  for {label, seconds_from_end} <- [{"while it is under way", -1}, {"at its end", 0}] do
    test "refuses to mark a scheduled event as took place #{label}, recording nothing" do
      {event, _event_drafted} = draft()
      scheduled = %{event | status: :scheduled}
      now = DateTime.add(Schedule.ends_at(@schedule), unquote(seconds_from_end), :second)

      assert Event.mark_took_place(scheduled, now) == {:error, :not_ended}
    end
  end

  # Only a scheduled event has a date fixed for good: a tentative date of
  # one gauging interest passing says nothing, a draft was never
  # published, a cancelled event is off, and the others took place already.
  for status <- [
        :draft,
        :gauging_interest,
        :picking_a_date,
        :took_place,
        :settling_up,
        :done,
        :cancelled
      ] do
    test "refuses to mark an event that is #{status} as took place, whatever its end, recording nothing" do
      {event, _event_drafted} = draft()
      not_scheduled = %{event | status: unquote(status)}
      after_its_end = DateTime.add(Schedule.ends_at(@schedule), 1, :second)

      assert Event.mark_took_place(not_scheduled, after_its_end) == {:error, :not_scheduled}
    end
  end

  # The archiving delay, counted from the instant the event was marked,
  # leaves room for remaining expenses: once it has passed, the event is
  # archived, Done.
  test "archives an event that took place once its archiving delay has passed, recording EventArchived" do
    expected = {:done, [%EventArchived{event_id: @event_id}]}
    {event, _event_drafted} = draft()
    took_place = %{event | status: :took_place, took_place_at: @took_place_at}

    now =
      @took_place_at |> DateTime.add(@archiving_delay, :millisecond) |> DateTime.add(1, :second)

    {:ok, archived, recorded} = Event.archive(took_place, now, @archiving_delay)

    assert {archived.status, recorded} == expected
  end

  # Until its archiving delay has passed, remaining expenses may still be
  # recorded on an event that took place. A delay ending at the current
  # instant has not passed, as an end at it has not.
  for {label, seconds_from_due} <- [
        {"before its archiving delay has passed", -1},
        {"as its archiving delay ends", 0}
      ] do
    test "refuses to archive an event that took place #{label}, recording nothing" do
      {event, _event_drafted} = draft()
      took_place = %{event | status: :took_place, took_place_at: @took_place_at}

      now =
        @took_place_at
        |> DateTime.add(@archiving_delay, :millisecond)
        |> DateTime.add(unquote(seconds_from_due), :second)

      assert Event.archive(took_place, now, @archiving_delay) == {:error, :not_due}
    end
  end

  # An event archived already is answered as it is, whatever the instant:
  # archiving it again is harmless.
  test "answers the archiving of an event done already with the event as it is, recording nothing" do
    {event, _event_drafted} = draft()
    done = %{event | status: :done}

    assert Event.archive(done, @took_place_at, @archiving_delay) == {:ok, done, []}
  end

  # Only an event that took place is over: the ones before it are not,
  # one settling up still has transfers open, and a cancelled one is off,
  # its post closed by the cancel.
  for status <- [
        :draft,
        :gauging_interest,
        :picking_a_date,
        :scheduled,
        :settling_up,
        :cancelled
      ] do
    test "refuses to archive an event that is #{status}, recording nothing" do
      {event, _event_drafted} = draft()
      not_took_place = %{event | status: unquote(status)}

      long_after = DateTime.add(@took_place_at, 365, :day)

      assert Event.archive(not_took_place, long_after, @archiving_delay) ==
               {:error, :not_took_place}
    end
  end

  # The invariants the table's checks hold too: a forum post reference
  # exactly once the event was published, cancelled or not, and its first
  # post kept whatever is recorded after it. Each command answers as a
  # model of the rules says, with the domain events it records: only a
  # draft is published (`:not_a_draft` first), and only while its start
  # has not passed (`:start_passed`), publishing at a chance instant
  # before the start, at it, or after it, often within seconds of it; an
  # organizer cancels it from any of those statuses, once, until it took
  # place (`:already_took_place`); and only a scheduled event is marked as
  # took place (`:not_scheduled` first), once its end has passed
  # (`:not_ended`), at a chance instant around its end, as publishing's is
  # around its start; and only an event that took place is archived, as
  # done, once (`:not_took_place` otherwise), once its archiving delay has
  # passed since it was marked (`:not_due`), at a chance instant around
  # the end of that delay.
  property "keeps its forum post reference exactly once published, and its first post, whatever is asked at whatever instant" do
    channel_ids =
      map(integer(1..20), &ChannelId.new!(Integer.to_string(1_578_694_137_836_732_400 + &1)))

    # The narrow bands reach instants within the start's minute in almost
    # every run, which a uniform draw over a day seldom does.
    seconds_from_start =
      one_of([
        integer(-@seconds_in_a_day..-1),
        integer(-@seconds_in_two_minutes..-1),
        constant(0),
        integer(1..@seconds_in_two_minutes),
        integer(1..@seconds_in_a_day)
      ])

    publish_instants = map(seconds_from_start, &DateTime.add(@schedule.starts_at, &1, :second))

    mark_instants =
      map(seconds_from_start, &DateTime.add(Schedule.ends_at(@schedule), &1, :second))

    archive_instants =
      map(
        seconds_from_start,
        &(Schedule.ends_at(@schedule)
          |> DateTime.add(@archiving_delay, :millisecond)
          |> DateTime.add(&1, :second))
      )

    command =
      one_of([
        tuple({constant(:publish), channel_ids, publish_instants}),
        tuple({constant(:record), channel_ids}),
        constant({:cancel}),
        tuple({constant(:mark_took_place), mark_instants}),
        tuple({constant(:archive), archive_instants})
      ])

    check all commands <- list_of(command, max_length: 8) do
      {event, _event_drafted} = draft()

      {final, model} =
        Enum.reduce(commands, {event, @drafted_model}, fn command, {event, model} ->
          {expected_outcome, model} = model_command(model, command)
          result = apply_command(event, command)

          assert outcome(result) == expected_outcome

          case result do
            {:ok, changed, _recorded} -> {changed, model}
            {:error, _reason} -> {event, model}
          end
        end)

      assert is_nil(final.forum_post) == not model.published?
      assert final.status == :cancelled == model.cancelled?
      assert final.status == :took_place == (model.took_place? and not model.done?)
      assert final.status == :done == model.done?
      assert model.first_post == (final.forum_post && final.forum_post.post_id)
    end
  end

  defp apply_command(event, {:publish, forum_channel_id, now}) do
    with {:ok, published, event_published} <- Event.publish(event, forum_channel_id, now),
         do: {:ok, published, [event_published]}
  end

  defp apply_command(event, {:record, post_id}) do
    with {:ok, recorded} <- Event.record_forum_post(event, post_id), do: {:ok, recorded, []}
  end

  defp apply_command(event, {:cancel}), do: Event.cancel(event, @drafter)

  defp apply_command(event, {:mark_took_place, now}), do: Event.mark_took_place(event, now)

  defp apply_command(event, {:archive, now}), do: Event.archive(event, now, @archiving_delay)

  defp apply_date_command(event, {:publish_call}) do
    with {:ok, published, event_published} <- Event.publish(event, @forum_channel_id, @now),
         do: {:ok, published, [event_published]}
  end

  defp apply_date_command(event, {:set_date}), do: Event.set_date(event, @schedule, @drafter)
  defp apply_date_command(event, {:cancel}), do: Event.cancel(event, @drafter)

  defp changed(_event, {:ok, changed, _recorded}), do: changed
  defp changed(event, {:error, _reason}), do: event

  # The model of a call for interest's date: its status, and whether its
  # date was set.
  defp date_model({:draft, date_set?}, {:publish_call}),
    do: {{:ok, [EventPublished]}, {:gauging_interest, date_set?}}

  defp date_model(model, {:publish_call}), do: {{:error, :not_a_draft}, model}

  defp date_model({:gauging_interest, _date_set?}, {:set_date}),
    do: {{:ok, [EventScheduled]}, {:scheduled, true}}

  defp date_model({:draft, _date_set?} = model, {:set_date}),
    do: {{:error, :not_published}, model}

  defp date_model({:scheduled, _date_set?} = model, {:set_date}),
    do: {{:error, :already_scheduled}, model}

  defp date_model({:cancelled, _date_set?} = model, {:set_date}),
    do: {{:error, :already_cancelled}, model}

  defp date_model({:cancelled, _date_set?} = model, {:cancel}), do: {{:ok, []}, model}

  defp date_model({_status, date_set?}, {:cancel}),
    do: {{:ok, [EventCancelled]}, {:cancelled, date_set?}}

  defp outcome({:ok, _changed, recorded}), do: {:ok, Enum.map(recorded, & &1.__struct__)}
  defp outcome({:error, reason}), do: {:error, reason}

  # The model: the outcome a command should have, and the model after it.
  defp model_command(%{took_place?: true} = model, {:cancel}),
    do: {{:error, :already_took_place}, model}

  defp model_command(%{cancelled?: true} = model, {:cancel}), do: {{:ok, []}, model}

  defp model_command(model, {:cancel}),
    do: {{:ok, [EventCancelled]}, %{model | cancelled?: true}}

  defp model_command(%{published?: published?, cancelled?: cancelled?} = model, {:publish, _, _})
       when published? or cancelled?,
       do: {{:error, :not_a_draft}, model}

  defp model_command(model, {:publish, _forum_channel_id, now}) do
    case DateTime.compare(@schedule.starts_at, now) do
      :lt -> {{:error, :start_passed}, model}
      _not_passed -> {{:ok, [EventPublished]}, %{model | published?: true}}
    end
  end

  defp model_command(
         %{published?: published?, cancelled?: cancelled?} = model,
         {:mark_took_place, _}
       )
       when not published? or cancelled?,
       do: {{:error, :not_scheduled}, model}

  defp model_command(%{took_place?: true} = model, {:mark_took_place, _now}),
    do: {{:error, :not_scheduled}, model}

  defp model_command(model, {:mark_took_place, now}) do
    case DateTime.compare(Schedule.ends_at(@schedule), now) do
      :lt -> {{:ok, [EventTookPlace]}, %{model | took_place?: true, took_place_at: now}}
      _not_passed -> {{:error, :not_ended}, model}
    end
  end

  defp model_command(%{done?: true} = model, {:archive, _now}), do: {{:ok, []}, model}

  defp model_command(%{took_place?: true, took_place_at: took_place_at} = model, {:archive, now}) do
    case DateTime.compare(DateTime.add(took_place_at, @archiving_delay, :millisecond), now) do
      :lt -> {{:ok, [EventArchived]}, %{model | done?: true}}
      _not_passed -> {{:error, :not_due}, model}
    end
  end

  defp model_command(model, {:archive, _now}), do: {{:error, :not_took_place}, model}

  defp model_command(%{published?: false} = model, {:record, _post_id}),
    do: {{:error, :not_published}, model}

  defp model_command(%{first_post: nil} = model, {:record, post_id}),
    do: {{:ok, []}, %{model | first_post: post_id}}

  defp model_command(%{first_post: post_id} = model, {:record, post_id}), do: {{:ok, []}, model}

  defp model_command(model, {:record, _post_id}), do: {{:error, :another_post_recorded}, model}

  defp event_of_kind(:call_for_interest_with_a_date) do
    {event, _event_drafted} = draft(:call_for_interest)
    %{event | status: :gauging_interest}
  end

  defp event_of_kind(:call_for_interest_dated) do
    {:ok, scheduled, _recorded} =
      Event.set_date(event_of_kind(:call_for_interest_with_a_date), @schedule, @drafter)

    scheduled
  end

  defp event_of_kind(:call_for_interest_with_no_date) do
    {event, _event_drafted} =
      Event.draft(
        @event_id,
        @discord_server_id,
        @drafter,
        @title,
        @description,
        :call_for_interest,
        nil,
        nil
      )

    event
  end

  defp event_of_kind(:fixed_date) do
    {event, _event_drafted} = draft(:fixed_date)
    event
  end

  defp event_of_kind(:fixed_date_published) do
    {:ok, published, _event_published} =
      Event.publish(event_of_kind(:fixed_date), @forum_channel_id, @now)

    published
  end

  defp draft(mode \\ :fixed_date),
    do:
      Event.draft(
        @event_id,
        @discord_server_id,
        @drafter,
        @title,
        @description,
        mode,
        @schedule,
        nil
      )

  # A poll of two evenings, opened on the event.
  defp date_poll do
    {:ok, poll} =
      DatePoll.open(
        %{
          id: DatePollId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a01"),
          event_id: @event_id,
          options: [
            %DateOption{
              id: DateOptionId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a02"),
              starts_at: ~U[2027-06-12 16:00:00Z]
            },
            %DateOption{
              id: DateOptionId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a03"),
              starts_at: ~U[2027-06-13 16:00:00Z]
            }
          ],
          duration: EventDuration.new!(180),
          time_zone: TimeZone.new!("Europe/Paris"),
          deadline_at: ~U[2027-06-09 16:00:00Z],
          bump_every_day: false
        },
        @now
      )

    poll
  end
end
