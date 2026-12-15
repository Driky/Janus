defmodule Server.EventPlanning.Application.FindEventsByNameTest do
  use Server.DataCase, async: true

  import Server.SnowflakeFixture

  alias Server.EventPlanning.Application.CancelEvent
  alias Server.EventPlanning.Application.DeclareInterest
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.FindEventsByName
  alias Server.EventPlanning.Application.MarkEventsTookPlace
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoDatePollRepository
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.EctoParticipationRepository

  @now ~U[2026-12-06 12:00:00Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @reader_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"

  # Each test drafts in a Discord server of its own, so the events other
  # tests draft beside it never match.
  setup do
    {:ok, discord_server_id: unique_snowflake()}
  end

  test "finds the published events of the Discord server whose title contains the name",
       %{discord_server_id: discord_server_id} do
    name = "games"
    board_games = publish!(discord_server_id, "Board games night")
    _picnic = publish!(discord_server_id, "Picnic by the lake")
    expected_event_ids = [board_games.id]

    {:ok, found} = find(discord_server_id, @reader_id, name)

    assert Enum.map(found, & &1.event.id) == expected_event_ids
  end

  # A draft is private to its organizers until it is published, so only
  # they find it, as Event.visible_to?/2 has it.
  test "finds a draft for its organizer, and for nobody else",
       %{discord_server_id: discord_server_id} do
    name = "Picnic"
    draft = draft!(discord_server_id, "Picnic by the lake")
    expected = %{organizer: [draft.id], other_person: [], no_person: []}

    found = %{
      organizer: found_ids(discord_server_id, @organizer_id, name),
      other_person: found_ids(discord_server_id, @reader_id, name),
      no_person: found_ids(discord_server_id, nil, name)
    }

    assert found == expected
  end

  # A member types the name as it comes to mind, and Discord sends what
  # they typed, the spaces around it included.
  for {label, name} <- [
        {"in another case", "GAMES"},
        {"with whitespace around it", "  games\t"}
      ] do
    test "finds the events whose title contains the name #{label}",
         %{discord_server_id: discord_server_id} do
      board_games = publish!(discord_server_id, "Board games night")
      expected_event_ids = [board_games.id]

      found = found_ids(discord_server_id, @reader_id, unquote(name))

      assert found == expected_event_ids
    end
  end

  # LIKE reads % and _ as wildcards and the backslash as its escape, so a
  # name holding one would match titles that do not contain it.
  for {label, name, title} <- [
        {"a percent sign", "100%", "100 percent fun"},
        {"an underscore", "a_b", "axb"},
        {"a backslash", "a\\b", "ab"}
      ] do
    test "finds no event whose title only matches a name holding #{label} as a wildcard would",
         %{discord_server_id: discord_server_id} do
      _event = publish!(discord_server_id, unquote(title))
      expected_event_ids = []

      found = found_ids(discord_server_id, @reader_id, unquote(name))

      assert found == expected_event_ids
    end
  end

  test "finds an event whose title holds a like wildcard by a name holding it",
       %{discord_server_id: discord_server_id} do
    name = "100%"
    full_support = publish!(discord_server_id, "100% support night")
    _other = publish!(discord_server_id, "100 percent fun")
    expected_event_ids = [full_support.id]

    found = found_ids(discord_server_id, @reader_id, name)

    assert found == expected_event_ids
  end

  # The member has typed nothing yet when the command's option is focused.
  test "finds every event the reader may see when no name is given",
       %{discord_server_id: discord_server_id} do
    name = nil
    board_games = publish!(discord_server_id, "Board games night")
    picnic = publish!(discord_server_id, "Picnic by the lake")
    expected_event_ids = MapSet.new([board_games.id, picnic.id])

    found = found_ids(discord_server_id, @reader_id, name)

    assert MapSet.new(found) == expected_event_ids
  end

  # An EventId is a UUIDv7, which orders events by the millisecond they
  # were drafted in; two drafted within one millisecond are ordered by its
  # random bits, so the expected order is the IDs', as Postgres sorts a
  # UUID, byte by byte, as its lowercase hex sorts.
  test "finds the events newest drafted first, by their EventId",
       %{discord_server_id: discord_server_id} do
    name = "night"
    first_drafted = publish!(discord_server_id, "Board games night")
    last_drafted = publish!(discord_server_id, "Quiz night")
    expected_event_ids = newest_first([first_drafted, last_drafted])

    found = found_ids(discord_server_id, @reader_id, name)

    assert found == expected_event_ids
  end

  # Discord takes at most 25 choices in an autocomplete's answer.
  test "finds at most 25 events, the newest drafted", %{discord_server_id: discord_server_id} do
    name = "night"
    limit = 25
    published = for number <- 1..(limit + 1), do: publish!(discord_server_id, "Night #{number}")
    expected_event_ids = published |> newest_first() |> Enum.take(limit)

    found = found_ids(discord_server_id, @reader_id, name)

    assert found == expected_event_ids
  end

  # The bot's choice shows no status yet, but the event list, which
  # shares the entry, does.
  test "gives the reader's own participation in each event found, none where they have none",
       %{discord_server_id: discord_server_id} do
    name = "night"
    board_games = publish!(discord_server_id, "Board games night")
    quiz = publish!(discord_server_id, "Quiz night")
    {:ok, interest} = declare(board_games.id.value, @reader_id)
    expected = %{quiz.id => nil, board_games.id => interest}

    {:ok, found} = find(discord_server_id, @reader_id, name)

    assert Map.new(found, &{&1.event.id, &1.participation}) == expected
  end

  test "leaves out the events of another Discord server", %{discord_server_id: discord_server_id} do
    name = "Board games"
    other_discord_server_id = unique_snowflake()
    _elsewhere = publish!(other_discord_server_id, "Board games night")
    expected_event_ids = []

    found = found_ids(discord_server_id, @reader_id, name)

    assert found == expected_event_ids
  end

  # The visibility rule is GetEvent's, whatever the status: a published
  # event stays visible once cancelled or past, and a cancelled draft
  # stays private to its organizers.
  for {label, arrangement, reader} <- [
        {"a published event cancelled, to anyone", :cancelled, @reader_id},
        {"a draft cancelled, to its organizer", :cancelled_draft, @organizer_id},
        {"an event that took place, to anyone", :took_place, @reader_id}
      ] do
    test "finds #{label}", %{discord_server_id: discord_server_id} do
      name = "Board games"
      event = arrange(unquote(arrangement), discord_server_id, "Board games night")
      expected_event_ids = [event.id]

      found = found_ids(discord_server_id, unquote(reader), name)

      assert found == expected_event_ids
    end
  end

  # The read restates Event.visible_to?/2 in SQL; the two must agree on
  # every status and every kind of reader, a cancelled draft above all,
  # which stays private to its organizers.
  for {label, reader} <- [
        {"its organizer", @organizer_id},
        {"another Person", @reader_id},
        {"a reader with no Person", nil}
      ] do
    test "finds for #{label} exactly the events Event.visible_to?/2 lets them see",
         %{discord_server_id: discord_server_id} do
      name = "Board games"
      reader = unquote(reader)

      events =
        for arrangement <- [:draft, :cancelled_draft, :published, :cancelled, :took_place],
            do: arrange(arrangement, discord_server_id, "Board games #{arrangement}")

      expected_event_ids =
        events |> Enum.filter(&Event.visible_to?(&1, person_id(reader))) |> MapSet.new(& &1.id)

      found = found_ids(discord_server_id, reader, name)

      assert MapSet.new(found) == expected_event_ids
    end
  end

  defp person_id(nil = _no_person), do: nil
  defp person_id(person_id), do: PersonId.new!(person_id)

  defp arrange(:draft, discord_server_id, title), do: draft!(discord_server_id, title)
  defp arrange(:published, discord_server_id, title), do: publish!(discord_server_id, title)

  defp arrange(:cancelled, discord_server_id, title),
    do: cancel!(publish!(discord_server_id, title))

  defp arrange(:cancelled_draft, discord_server_id, title),
    do: cancel!(draft!(discord_server_id, title))

  # After the event's end, the scheduler's run marks it Took place.
  defp arrange(:took_place, discord_server_id, title) do
    published = publish!(discord_server_id, title)
    after_its_end = ~U[2027-06-13 12:00:00Z]
    batch_size = 100
    %{marked: marked} = MarkEventsTookPlace.run(EctoEventRepository, after_its_end, batch_size)
    true = marked >= 1
    published
  end

  defp cancel!(event) do
    {:ok, cancelled} =
      CancelEvent.run(EctoEventRepository, EctoDatePollRepository, %{
        event_id: event.id.value,
        acting_person_id: @organizer_id
      })

    cancelled
  end

  defp declare(event_id, person_id) do
    DeclareInterest.run(EctoEventRepository, EctoParticipationRepository, %{
      event_id: event_id,
      acting_person_id: person_id
    })
  end

  defp newest_first(events),
    do: events |> Enum.map(& &1.id) |> Enum.sort_by(& &1.value, :desc)

  defp found_ids(discord_server_id, acting_person_id, name) do
    {:ok, found} = find(discord_server_id, acting_person_id, name)
    Enum.map(found, & &1.event.id)
  end

  defp find(discord_server_id, acting_person_id, name) do
    FindEventsByName.run(EctoEventRepository, EctoParticipationRepository, %{
      discord_server_id: discord_server_id,
      acting_person_id: acting_person_id,
      name: name
    })
  end

  # A draft by the organizer, published in its Discord server's forum
  # channel: Scheduled.
  defp publish!(discord_server_id, title) do
    draft = draft!(discord_server_id, title)

    {:ok, published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{event_id: draft.id.value, acting_person_id: @organizer_id},
        @now
      )

    published
  end

  # A draft by the organizer, private to them.
  defp draft!(discord_server_id, title) do
    {:ok, draft, :drafted} =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{
          acting_person_id: @organizer_id,
          idempotency_key: "discord-interaction:" <> unique_snowflake(),
          discord_server_id: discord_server_id,
          title: title,
          description: "",
          mode: "fixed_date",
          schedule: %{
            starts_at_local: "2027-06-12T18:00",
            time_zone: "Europe/Paris",
            duration_minutes: 180
          }
        },
        @now
      )

    draft
  end
end
