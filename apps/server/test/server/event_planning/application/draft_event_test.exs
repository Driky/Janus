defmodule Server.EventPlanning.Application.DraftEventTest do
  use Server.DataCase, async: true

  import Server.SnowflakeFixture

  alias Server.DomainEvents.OutboxRow
  alias Server.EventPlanning.Application.CancelEvent
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.Application.SetPlace
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.Place
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoDatePollRepository
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.EventRecord
  alias Server.EventPlanning.LateEventRepository

  @now ~U[2026-12-06 12:00:00Z]
  @acting_person_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @other_person_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5e"

  # The key of the requests a test makes, from a Discord interaction no
  # other test drafts with, so a retry within the test finds its request.
  setup do
    {:ok, idempotency_key: "discord-interaction:" <> unique_snowflake()}
  end

  # Paris is on UTC+2 in June.
  test "drafts the event the request describes, its start converted to UTC with the zone's rules",
       %{idempotency_key: idempotency_key} do
    expected = %{
      status: :draft,
      title: "Picnic by the lake",
      description: "  Bring something to share.  ",
      starts_at: ~U[2027-06-12 16:00:00Z],
      time_zone: "Europe/Paris",
      duration_minutes: 180,
      discord_server_id: "1100000000000000001",
      organizer_ids: [PersonId.new!(@acting_person_id)]
    }

    {:ok, event, :drafted} =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        request(idempotency_key, %{
          title: "  Picnic by the lake ",
          description: "  Bring something to share.  "
        }),
        @now
      )

    assert %{
             status: event.status,
             title: event.title.value,
             description: event.description.value,
             starts_at: event.schedule.starts_at,
             time_zone: event.schedule.time_zone.name,
             duration_minutes: event.schedule.duration.minutes,
             discord_server_id: event.discord_server_id.value,
             organizer_ids: event.organizer_ids
           } == expected

    assert EctoEventRepository.fetch(event.id) == {:ok, event}
  end

  # Draft again reuses what the organizer typed on the draft it drafts
  # again from. The place does not fit the form, so the server copies it
  # from that draft, as it holds it when the request is drafted.
  test "drafts again from a draft with the place that draft holds",
       %{idempotency_key: idempotency_key} do
    place = "The boathouse, north shore"
    source = drafted_with_place!(place)

    {:ok, event, :drafted} =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        request(idempotency_key, %{drafted_again_from: source.id.value}),
        @now
      )

    assert {event.place, EctoEventRepository.fetch(event.id)} ==
             {Place.new!(place), {:ok, event}}
  end

  # Nothing set the place on the new draft: it was drafted with it, so
  # drafting records its EventDrafted alone.
  test "records no PlaceSet for the place a draft is drafted again with",
       %{idempotency_key: idempotency_key} do
    source = drafted_with_place!("The boathouse, north shore")

    {:ok, event, :drafted} =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        request(idempotency_key, %{drafted_again_from: source.id.value}),
        @now
      )

    expected_types = ["EventDrafted"]

    types =
      Repo.all(
        from row in OutboxRow,
          where: fragment("?->>'event_id'", row.payload) == ^event.id.value,
          select: row.type
      )

    assert types == expected_types
  end

  # The form was opened from a draft whose start had passed; one published
  # or cancelled since still holds what its organizer typed, so its status
  # is not checked when the request is drafted.
  for {since, move_on!} <- [{"cancelled", :cancel!}, {"published", :publish!}] do
    test "drafts again from a draft #{since} since, with the place it holds",
         %{idempotency_key: idempotency_key} do
      place = "The boathouse, north shore"
      source = drafted_with_place!(place)
      unquote(move_on!)(source)

      {:ok, event, :drafted} =
        DraftEvent.run(
          EctoEventRepository,
          ForumChannelsStubs.WithForum,
          request(idempotency_key, %{drafted_again_from: source.id.value}),
          @now
        )

      assert event.place == Place.new!(place)
    end
  end

  # A call for interest: the organizer gauges interest before fixing a
  # date, so the request states no schedule, and the draft has none.
  test "drafts a call for interest, with no schedule, for a request that states none",
       %{idempotency_key: idempotency_key} do
    expected = %{status: :draft, schedule: nil}

    {:ok, event, :drafted} =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        request(idempotency_key, %{mode: "call_for_interest", schedule: nil}),
        @now
      )

    assert %{status: event.status, schedule: event.schedule} == expected
    assert EctoEventRepository.fetch(event.id) == {:ok, event}
  end

  # A call for interest may carry a tentative date: the organizer gauges
  # interest around it, and fixes it for good later.
  test "drafts a call for interest with a tentative date, keeping its mode and that date",
       %{idempotency_key: idempotency_key} do
    expected = %{
      status: :draft,
      mode: :call_for_interest,
      starts_at: ~U[2027-06-12 16:00:00Z],
      time_zone: "Europe/Paris",
      duration_minutes: 180
    }

    {:ok, event, :drafted} =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        request(idempotency_key, %{mode: "call_for_interest"}),
        @now
      )

    assert %{
             status: event.status,
             mode: event.mode,
             starts_at: event.schedule.starts_at,
             time_zone: event.schedule.time_zone.name,
             duration_minutes: event.schedule.duration.minutes
           } == expected

    assert EctoEventRepository.fetch(event.id) == {:ok, event}
  end

  # A client older than the mode states it by the schedule alone, as the
  # server took it before: a schedule is a fixed date, no schedule a call
  # for interest.
  for {label, schedule_changes, expected_mode} <- [
        {"a schedule", %{}, :fixed_date},
        {"no schedule", nil, :call_for_interest}
      ] do
    test "drafts a request with #{label} and no mode as a #{expected_mode}",
         %{idempotency_key: idempotency_key} do
      input =
        idempotency_key
        |> request(%{schedule: unquote(Macro.escape(schedule_changes))})
        |> Map.put(:mode, nil)

      {:ok, event, :drafted} =
        DraftEvent.run(EctoEventRepository, ForumChannelsStubs.WithForum, input, @now)

      assert event.mode == unquote(expected_mode)
    end
  end

  # A request with no mode means the mode its schedule states, so under one
  # key it is the same request as one stating that mode, whichever came
  # first, and another than one stating the other mode.
  for {label, first_mode, retry_mode, schedule_changes, same?} <- [
        {"a fixed date stated, retried with no mode", "fixed_date", nil, %{}, true},
        {"no mode, retried as a fixed date", nil, "fixed_date", %{}, true},
        {"a call for interest with no date, retried with no mode", "call_for_interest", nil, nil,
         true},
        {"no mode with a schedule, retried as a call for interest", nil, "call_for_interest", %{},
         false}
      ] do
    test "compares #{label} under one key by the mode the schedule states",
         %{idempotency_key: idempotency_key} do
      request = request(idempotency_key, %{schedule: unquote(Macro.escape(schedule_changes))})

      {:ok, first, :drafted} =
        DraftEvent.run(
          EctoEventRepository,
          ForumChannelsStubs.WithForum,
          %{request | mode: unquote(first_mode)},
          @now
        )

      result =
        DraftEvent.run(
          EctoEventRepository,
          ForumChannelsStubs.WithForum,
          %{request | mode: unquote(retry_mode)},
          @now
        )

      if unquote(same?),
        do: assert(result == {:ok, first, :replayed}),
        else: assert({:error, {:invalid, [:idempotency_key], _message}} = result)
    end
  end

  # A client that got no answer, as after a timeout once the first request
  # committed, sends the same request again with the same key.
  test "answers a retried request with the event the first one drafted, drafting nothing more", %{
    idempotency_key: idempotency_key
  } do
    expected_event_count = 1

    {:ok, first, :drafted} =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        request(idempotency_key),
        @now
      )

    retried =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        request(idempotency_key),
        @now
      )

    assert {retried, Repo.aggregate(EventRecord, :count)} ==
             {{:ok, first, :replayed}, expected_event_count}
  end

  # A call for interest retried states no schedule, as its first request
  # did: the same request under the same key.
  test "answers a retried call for interest with the event the first one drafted", %{
    idempotency_key: idempotency_key
  } do
    {:ok, first, :drafted} =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        request(idempotency_key, %{mode: "call_for_interest", schedule: nil}),
        @now
      )

    assert DraftEvent.run(
             EctoEventRepository,
             ForumChannelsStubs.WithForum,
             request(idempotency_key, %{mode: "call_for_interest", schedule: nil}),
             @now
           ) == {:ok, first, :replayed}
  end

  # The rules held when the first request drafted the event; a retry that
  # comes once its start has passed still gets it.
  test "answers a retry that comes after the start passed with the event the first one drafted",
       %{idempotency_key: idempotency_key} do
    later = ~U[2027-06-13 12:00:00Z]

    {:ok, first, :drafted} =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        request(idempotency_key),
        @now
      )

    assert DraftEvent.run(
             EctoEventRepository,
             ForumChannelsStubs.WithForum,
             request(idempotency_key),
             later
           ) ==
             {:ok, first, :replayed}
  end

  # Keys are unique per acting Person: two Persons' clients may happen on
  # the same one.
  test "drafts again for another Person under a key the first Person used", %{
    idempotency_key: idempotency_key
  } do
    other_person_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"
    expected_event_count = 2

    {:ok, _first, :drafted} =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        request(idempotency_key),
        @now
      )

    {:ok, _second, :drafted} =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        request(idempotency_key, %{acting_person_id: other_person_id}),
        @now
      )

    assert Repo.aggregate(EventRecord, :count) == expected_event_count
  end

  # Two requests with one key raced: this one looked before the other
  # committed, so it found no request, then met the key when it stored its
  # draft, which rolled back.
  test "answers the loser of a race between two requests with one key as a retry", %{
    idempotency_key: idempotency_key
  } do
    expected_event_count = 1

    {:ok, winner, :drafted} =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        request(idempotency_key),
        @now
      )

    loser =
      DraftEvent.run(
        LateEventRepository,
        ForumChannelsStubs.WithForum,
        request(idempotency_key),
        @now
      )

    assert {loser, Repo.aggregate(EventRecord, :count)} ==
             {{:ok, winner, :replayed}, expected_event_count}
  end

  # A key names one draft: reusing it for another request is a client's
  # mistake, which a replay would hide.
  for {label, changes} <- [
        {"another title", %{title: "Picnic by the river"}},
        {"another description", %{description: ""}},
        {"another Discord server", %{discord_server_id: "1100000000000000002"}},
        {"another start", %{schedule: %{starts_at_local: "2027-06-12T19:00"}}},
        {"another zone", %{schedule: %{time_zone: "Europe/London"}}},
        {"another duration", %{schedule: %{duration_minutes: 120}}},
        {"another mode, the same date tentative", %{mode: "call_for_interest"}}
      ] do
    test "refuses a request with #{label} under a key the acting Person already used", %{
      idempotency_key: idempotency_key
    } do
      expected_field_path = [:idempotency_key]
      expected_event_count = 1

      {:ok, _first, :drafted} =
        DraftEvent.run(
          EctoEventRepository,
          ForumChannelsStubs.WithForum,
          request(idempotency_key),
          @now
        )

      result =
        DraftEvent.run(
          EctoEventRepository,
          ForumChannelsStubs.WithForum,
          request(idempotency_key, unquote(Macro.escape(changes))),
          @now
        )

      assert {:error, {:invalid, ^expected_field_path, _message}} = result
      assert Repo.aggregate(EventRecord, :count) == expected_event_count
    end
  end

  # A key names one draft: a retry answers the event it drafted, with the
  # place copied when it was drafted, whatever its source holds since.
  test "answers a retry of a request drafted again with the event it drafted, whatever its source's place became",
       %{idempotency_key: idempotency_key} do
    place = "The boathouse, north shore"
    source = drafted_with_place!(place)
    request = request(idempotency_key, %{drafted_again_from: source.id.value})

    {:ok, first, :drafted} =
      DraftEvent.run(EctoEventRepository, ForumChannelsStubs.WithForum, request, @now)

    {:ok, _source} =
      SetPlace.run(EctoEventRepository, %{
        event_id: source.id.value,
        acting_person_id: @acting_person_id,
        place: "The lakeside pavilion"
      })

    retried = DraftEvent.run(EctoEventRepository, ForumChannelsStubs.WithForum, request, @now)

    assert {retried, first.place} == {{:ok, first, :replayed}, Place.new!(place)}
  end

  # The draft drafted again from is part of what a key names, as any other
  # field of the request: reusing the key with another source, or with
  # none, is a client's mistake, refused naming the key.
  test "refuses a key that drafted a new event, reused to draft again from a draft",
       %{idempotency_key: idempotency_key} do
    expected_field_path = [:idempotency_key]
    source = drafted_with_place!("The boathouse")

    {:ok, _first, :drafted} =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        request(idempotency_key, %{drafted_again_from: nil}),
        @now
      )

    result =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        request(idempotency_key, %{drafted_again_from: source.id.value}),
        @now
      )

    assert {:error, {:invalid, ^expected_field_path, _message}} = result
  end

  test "refuses a key that drafted again from a draft, reused to draft again from another",
       %{idempotency_key: idempotency_key} do
    expected_field_path = [:idempotency_key]
    first_source = drafted_with_place!("The boathouse")
    other_source = drafted_with_place!("The lakeside pavilion")

    {:ok, _first, :drafted} =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        request(idempotency_key, %{drafted_again_from: first_source.id.value}),
        @now
      )

    result =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        request(idempotency_key, %{drafted_again_from: other_source.id.value}),
        @now
      )

    assert {:error, {:invalid, ^expected_field_path, _message}} = result
  end

  test "refuses a key that drafted again from a draft, reused for a new event",
       %{idempotency_key: idempotency_key} do
    expected_field_path = [:idempotency_key]
    source = drafted_with_place!("The boathouse")

    {:ok, _first, :drafted} =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        request(idempotency_key, %{drafted_again_from: source.id.value}),
        @now
      )

    result =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        request(idempotency_key, %{drafted_again_from: nil}),
        @now
      )

    assert {:error, {:invalid, ^expected_field_path, _message}} = result
  end

  # The mode is part of what a key names: a call for interest and a fixed
  # date are two drafts, whichever came first.
  for {label, first_changes, then_changes} <- [
        {"a call for interest under a key that drafted a fixed date", %{},
         %{mode: "call_for_interest", schedule: nil}},
        {"a fixed date under a key that drafted a call for interest",
         %{mode: "call_for_interest", schedule: nil}, %{}}
      ] do
    test "refuses #{label}", %{idempotency_key: idempotency_key} do
      expected_field_path = [:idempotency_key]
      expected_event_count = 1

      {:ok, _first, :drafted} =
        DraftEvent.run(
          EctoEventRepository,
          ForumChannelsStubs.WithForum,
          request(idempotency_key, unquote(Macro.escape(first_changes))),
          @now
        )

      result =
        DraftEvent.run(
          EctoEventRepository,
          ForumChannelsStubs.WithForum,
          request(idempotency_key, unquote(Macro.escape(then_changes))),
          @now
        )

      assert {:error, {:invalid, ^expected_field_path, _message}} = result
      assert Repo.aggregate(EventRecord, :count) == expected_event_count
    end
  end

  # Each rule the domain holds, named by the path to the field that broke
  # it, as the web layer turns it into a 422's JSON pointer. Paris moves
  # its clocks forward at 02:00 on March 28, 2027.
  for {label, changes, field_path} <- [
        {"an acting Person ID that is not a UUIDv7",
         %{acting_person_id: "0193a3b4-7c1e-4d2f-8a9b-0c1d2e3f4a5b"}, [:acting_person_id]},
        {"an empty idempotency key", %{idempotency_key: ""}, [:idempotency_key]},
        {"a Discord server ID with a final newline",
         %{discord_server_id: "1100000000000000001\n"}, [:server, :discord_server_id]},
        {"a title that is only whitespace", %{title: "   "}, [:title]},
        {"a description over 4000 characters", %{description: String.duplicate("a", 4001)},
         [:description]},
        {"a start that is no day of the calendar",
         %{schedule: %{starts_at_local: "2027-02-30T18:00"}}, [:schedule, :starts_at_local]},
        {"a start the zone's clocks skip", %{schedule: %{starts_at_local: "2027-03-28T02:30"}},
         [:schedule, :starts_at_local]},
        {"a start in the past", %{schedule: %{starts_at_local: "2026-12-06T12:59"}},
         [:schedule, :starts_at_local]},
        {"a zone the IANA database does not name", %{schedule: %{time_zone: "Europe/Pariss"}},
         [:schedule, :time_zone]},
        {"a duration over 30 days", %{schedule: %{duration_minutes: 43_201}},
         [:schedule, :duration_minutes]},
        {"a fixed date with no schedule", %{schedule: nil}, [:schedule]}
      ] do
    test "refuses #{label}, naming the field, and drafts nothing", %{
      idempotency_key: idempotency_key
    } do
      field_path = unquote(field_path)

      result =
        DraftEvent.run(
          EctoEventRepository,
          ForumChannelsStubs.WithForum,
          request(idempotency_key, unquote(Macro.escape(changes))),
          @now
        )

      assert {:error, {:invalid, ^field_path, _message}} = result
      assert Repo.aggregate(EventRecord, :count) == 0
    end
  end

  # The source is checked once every field of the request holds, as the
  # last of its checks: a form opened by Draft again names it, and the
  # member puts right what they typed first.
  test "refuses a field that breaks its rule before a source the acting Person may not draft again from",
       %{idempotency_key: idempotency_key} do
    expected_field_path = [:title]
    changes = %{title: "   ", drafted_again_from: source_id(:missing)}

    result =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        request(idempotency_key, changes),
        @now
      )

    assert {:error, {:invalid, ^expected_field_path, _message}} = result
  end

  # Only a draft the acting Person organizes is drafted again from. Any
  # other source is refused with one message, so the answer tells nothing
  # of an event the Person may not see.
  for {label, source} <- [
        {"an ID no event has", :missing},
        {"an ID that is no EventId", :not_an_event_id},
        {"a draft of another Person", :someone_elses_draft},
        {"an event another Person published", :someone_elses_published_event}
      ] do
    test "refuses to draft again from #{label}, naming the field, and drafts nothing", %{
      idempotency_key: idempotency_key
    } do
      expected_error =
        {:invalid, [:drafted_again_from],
         "no event you organize has this ID: draft again from one of your own"}

      drafted_again_from = source_id(unquote(source))
      event_count = Repo.aggregate(EventRecord, :count)

      result =
        DraftEvent.run(
          EctoEventRepository,
          ForumChannelsStubs.WithForum,
          request(idempotency_key, %{drafted_again_from: drafted_again_from}),
          @now
        )

      assert {result, Repo.aggregate(EventRecord, :count)} ==
               {{:error, expected_error}, event_count}
    end
  end

  # No Discord server admin ran /setup in the Discord server yet, so an
  # event drafted there could never be published: nothing is drafted, and
  # the client tells the member so. An outbox row is recorded with each
  # draft, so none means nothing was.
  test "refuses to draft in a Discord server with no forum channel, and drafts nothing", %{
    idempotency_key: idempotency_key
  } do
    expected_counts = {0, 0}

    result =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithoutForum,
        request(idempotency_key),
        @now
      )

    assert result == {:error, :no_forum_channel}

    assert {Repo.aggregate(EventRecord, :count), Repo.aggregate(OutboxRow, :count)} ==
             expected_counts
  end

  # The forum channel is read once the Discord server ID is valid, and
  # before the other fields: without one, nothing else in the request could
  # make a draft there publishable, so a client is told to run /setup
  # first rather than to fix a field it would then be refused for anyway.
  test "refuses a request in a Discord server with no forum channel for that alone, whatever else breaks a rule",
       %{idempotency_key: idempotency_key} do
    expected_result = {:error, :no_forum_channel}

    changes = %{
      title: "   ",
      schedule: %{starts_at_local: "2026-12-06T12:59"},
      drafted_again_from: source_id(:missing)
    }

    result =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithoutForum,
        request(idempotency_key, changes),
        @now
      )

    assert result == expected_result
  end

  # A Discord server ID that breaks its rule names no Discord server whose
  # forum channel could be read.
  test "refuses a Discord server ID that breaks its rule for that, before reading any forum channel",
       %{idempotency_key: idempotency_key} do
    expected_field_path = [:server, :discord_server_id]
    changes = %{discord_server_id: "1100000000000000001\n"}

    result =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithoutForum,
        request(idempotency_key, changes),
        @now
      )

    assert {:error, {:invalid, ^expected_field_path, _message}} = result
  end

  # A draft as the web layer passes it on, with `changes` over it; a
  # schedule of nil states none, as a call for interest does.
  defp request(idempotency_key, changes \\ %{}) do
    {schedule_changes, changes} = Map.pop(changes, :schedule, %{})

    Map.merge(
      %{
        acting_person_id: @acting_person_id,
        idempotency_key: idempotency_key,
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
      changes
    )
    |> Map.update!(:schedule, &schedule(&1, schedule_changes))
  end

  # The ID of a source to draft again from, of each kind the use case
  # refuses.
  defp source_id(:missing), do: "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a99"
  # A UUID, as the API takes it, but not a UUIDv7, as every EventId is.
  defp source_id(:not_an_event_id), do: "0193a3b4-7c1e-4d2f-8a9b-0c1d2e3f4a99"

  defp source_id(:someone_elses_draft),
    do: drafted_with_place!("Their garden", @other_person_id).id.value

  # Every reader sees a published event: seeing it makes nobody one of
  # its organizers.
  defp source_id(:someone_elses_published_event) do
    source = drafted_with_place!("Their garden", @other_person_id)

    {:ok, _published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{event_id: source.id.value, acting_person_id: @other_person_id},
        @now
      )

    source.id.value
  end

  # The acting Person cancels their own `source`.
  defp cancel!(source) do
    {:ok, _cancelled} =
      CancelEvent.run(EctoEventRepository, EctoDatePollRepository, %{
        event_id: source.id.value,
        acting_person_id: @acting_person_id
      })
  end

  # The acting Person publishes their own `source`.
  defp publish!(source) do
    {:ok, _published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{event_id: source.id.value, acting_person_id: @acting_person_id},
        @now
      )
  end

  # A draft of the acting Person, drafted under a key of its own, whose
  # place they then set to `place`.
  defp drafted_with_place!(place, acting_person_id \\ @acting_person_id) do
    {:ok, source, :drafted} =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        request("discord-interaction:" <> unique_snowflake(), %{
          acting_person_id: acting_person_id
        }),
        @now
      )

    {:ok, source} =
      SetPlace.run(EctoEventRepository, %{
        event_id: source.id.value,
        acting_person_id: acting_person_id,
        place: place
      })

    source
  end

  defp schedule(_schedule, nil = _no_schedule), do: nil
  defp schedule(schedule, schedule_changes), do: Map.merge(schedule, schedule_changes)
end
