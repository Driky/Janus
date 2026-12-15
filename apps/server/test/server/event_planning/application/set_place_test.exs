defmodule Server.EventPlanning.Application.SetPlaceTest do
  use Server.DataCase, async: true

  import Ecto.Query
  import Server.SnowflakeFixture

  alias Server.DomainEvents.OutboxRow
  alias Server.EventPlanning.Application.CancelEvent
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.MarkEventsTookPlace
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.Application.SetPlace
  alias Server.EventPlanning.Domain.Place
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoDatePollRepository
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.LateEventRepository

  @now ~U[2026-12-06 12:00:00Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @discord_server_id "1100000000000000001"

  # The place and its domain event commit together, so the bot redraws the
  # status card of an event whose place is stored.
  test "sets the place of a scheduled event for its organizer, storing it and recording PlaceSet" do
    event = publish!()
    event_id = event.id.value
    place = "The lakeside pavilion"

    expected_recorded = [
      {"PlaceSet", %{"event_id" => event_id, "person_id" => @organizer_id, "place" => place}}
    ]

    {:ok, with_place} = set_place(event_id, @organizer_id, place)

    assert {with_place.place, stored_place(event), recorded("PlaceSet")} ==
             {Place.new!(place), Place.new!(place), expected_recorded}
  end

  # The API takes null for no place, as it answers one.
  test "clears the place of an event on a null place, recording PlaceSet with none" do
    event = publish!()
    event_id = event.id.value
    {:ok, _with_place} = set_place(event_id, @organizer_id, "The lakeside pavilion")

    {:ok, cleared} = set_place(event_id, @organizer_id, nil)

    assert {cleared.place, stored_place(event), List.last(recorded("PlaceSet"))} ==
             {nil, nil,
              {"PlaceSet",
               %{"event_id" => event_id, "person_id" => @organizer_id, "place" => nil}}}
  end

  # A retried submission is harmless: the place the event already has,
  # once trimmed, stores nothing and records no second PlaceSet.
  test "answers a set of the place the event already has, once trimmed, with the event, recording no second PlaceSet" do
    event = publish!()
    event_id = event.id.value
    place = "The lakeside pavilion"
    same_place_padded = "  The lakeside pavilion "
    {:ok, with_place} = set_place(event_id, @organizer_id, place)

    result = set_place(event_id, @organizer_id, same_place_padded)

    assert {result, stored_place(event), length(recorded("PlaceSet"))} ==
             {{:ok, with_place}, Place.new!(place), 1}
  end

  # Null and a blank place are both no place: clearing an event that has
  # none, either way, changes nothing.
  test "records nothing for clearing an event that has no place, on null then on a blank place" do
    event = publish!()
    event_id = event.id.value
    blank_place = "   "

    cleared_on_null = set_place(event_id, @organizer_id, nil)
    cleared_on_blank = set_place(event_id, @organizer_id, blank_place)

    assert {cleared_on_null, cleared_on_blank, stored_place(event), recorded("PlaceSet")} ==
             {{:ok, event}, {:ok, event}, nil, []}
  end

  # Every reader sees a published event, but only its organizers set its
  # place, whatever their role in its Discord server.
  test "refuses to set the place of a published event for a Person who does not organize it, recording nothing" do
    event = publish!()
    other_person_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"

    result = set_place(event.id.value, other_person_id, "The lakeside pavilion")

    assert {result, stored_place(event), recorded("PlaceSet")} ==
             {{:error, :not_an_organizer}, nil, []}
  end

  # A draft is private to its organizers: telling it apart from a missing
  # event would reveal it, as for cancelling.
  test "finds no event for a Person who does not organize the draft, and sets no place" do
    draft = draft!()
    other_person_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"

    result = set_place(draft.id.value, other_person_id, "The lakeside pavilion")

    assert {result, stored_place(draft), recorded("PlaceSet")} == {{:error, :not_found}, nil, []}
  end

  # The API spec takes any UUID, and EventIds are UUIDv7s only.
  for {label, event_id} <- [
        {"no event has", "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"},
        {"is a UUID of another version, which no event has",
         "0193a3b4-7c1e-4d2f-8a9b-0c1d2e3f4a5c"}
      ] do
    test "finds no event to set the place of under an ID #{label}" do
      assert set_place(unquote(event_id), @organizer_id, "The lakeside pavilion") ==
               {:error, :not_found}
    end
  end

  # The form caps the place where Discord counts its own way, and another
  # client may send anything: the domain's bound decides, naming the field.
  test "refuses a place over 1024 characters, naming the field, and sets no place" do
    event = publish!()
    too_long = String.duplicate("a", 1025)

    {:error, {:invalid, field_path, _message}} =
      set_place(event.id.value, @organizer_id, too_long)

    assert {field_path, stored_place(event), recorded("PlaceSet")} == {[:place], nil, []}
  end

  # A cancel, or the scheduler's marking, commits between this set's read
  # of the event, still taking a place, and its write, which the
  # repository then refuses: the event read again is refused as a set made
  # after it would be, and its place is never overwritten.
  for {label, competing_write, refusal, status} <- [
        {"a cancel", :cancel, :already_cancelled, :cancelled},
        {"the scheduler's marking", :mark_took_place, :already_took_place, :took_place}
      ] do
    test "refuses a set of the place that #{label} overtook, recording no PlaceSet" do
      event = publish!()
      event_id = event.id.value
      competing_write = unquote(competing_write)

      LateEventRepository.compete_before_set_place(fn -> compete(competing_write, event_id) end)

      result =
        SetPlace.run(LateEventRepository, %{
          event_id: event_id,
          acting_person_id: @organizer_id,
          place: "The lakeside pavilion"
        })

      assert {result, stored(event), recorded("PlaceSet")} ==
               {{:error, unquote(refusal)}, {unquote(status), nil}, []}
    end
  end

  # A set racing a publish of the same draft: the publish stores its forum
  # channel between this set's read and its write. The event stored is a
  # published event with the place, which every reader sees and whose post
  # the bot draws, so the answer must not show the draft as read, with no
  # forum post reference.
  test "answers a set of the place that a publish overtook with the published event, with its place" do
    draft = draft!()
    publish = %{event_id: draft.id.value, acting_person_id: @organizer_id}

    LateEventRepository.compete_before_set_place(fn ->
      PublishEvent.run(EctoEventRepository, ForumChannelsStubs.WithForum, publish, @now)
    end)

    result = SetPlace.run(LateEventRepository, Map.put(publish, :place, "The lakeside pavilion"))

    assert result == EctoEventRepository.fetch(draft.id)
  end

  # A retried submission of the place the draft already has, racing a
  # publish of it: the publish commits between this set's read and its
  # answer. The set stores nothing, yet the answer must show the event as
  # stored, published with its forum channel, never the draft as read.
  test "answers a set of the place the event already has with the event as stored, when a publish overtook it" do
    draft = draft!()
    place = "The lakeside pavilion"
    publish = %{event_id: draft.id.value, acting_person_id: @organizer_id}
    {:ok, _with_place} = set_place(draft.id.value, @organizer_id, place)

    LateEventRepository.compete_after_fetch(fn ->
      PublishEvent.run(EctoEventRepository, ForumChannelsStubs.WithForum, publish, @now)
    end)

    result = SetPlace.run(LateEventRepository, Map.put(publish, :place, place))

    assert {result, length(recorded("PlaceSet"))} ==
             {EctoEventRepository.fetch(draft.id), 1}
  end

  # A retried submission of the place the event already has, racing a
  # cancel or the scheduler's marking: it commits between this set's read
  # and its answer. The set stores nothing, yet it is refused as a set
  # made after it would be, never answered as if it had succeeded.
  for {label, competing_write, refusal, status} <- [
        {"a cancel", :cancel, :already_cancelled, :cancelled},
        {"the scheduler's marking", :mark_took_place, :already_took_place, :took_place}
      ] do
    test "refuses a set of the place the event already has that #{label} overtook" do
      event = publish!()
      event_id = event.id.value
      place = "The lakeside pavilion"
      competing_write = unquote(competing_write)
      {:ok, _with_place} = set_place(event_id, @organizer_id, place)

      LateEventRepository.compete_after_fetch(fn -> compete(competing_write, event_id) end)

      result =
        SetPlace.run(LateEventRepository, %{
          event_id: event_id,
          acting_person_id: @organizer_id,
          place: place
        })

      assert {result, stored(event), length(recorded("PlaceSet"))} ==
               {{:error, unquote(refusal)}, {unquote(status), Place.new!(place)}, 1}
    end
  end

  defp compete(:cancel, event_id),
    do:
      CancelEvent.run(EctoEventRepository, EctoDatePollRepository, %{
        event_id: event_id,
        acting_person_id: @organizer_id
      })

  # The draft starts at 18:00 in Paris, 16:00 UTC, for 180 minutes.
  defp compete(:mark_took_place, _event_id),
    do: MarkEventsTookPlace.run(EctoEventRepository, ~U[2027-06-12 19:00:01Z], 100)

  defp stored(event) do
    {:ok, stored} = EctoEventRepository.fetch(event.id)
    {stored.status, stored.place}
  end

  defp set_place(event_id, acting_person_id, place),
    do:
      SetPlace.run(EctoEventRepository, %{
        event_id: event_id,
        acting_person_id: acting_person_id,
        place: place
      })

  defp stored_place(event) do
    {:ok, stored} = EctoEventRepository.fetch(event.id)
    stored.place
  end

  defp recorded(type),
    do:
      Repo.all(
        from row in OutboxRow,
          where: row.type == ^type,
          order_by: [row.transaction_id, row.sequence],
          select: {row.type, row.payload}
      )

  defp publish! do
    draft = draft!()

    {:ok, published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{event_id: draft.id.value, acting_person_id: @organizer_id},
        @now
      )

    published
  end

  defp draft! do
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
          mode: "fixed_date",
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
