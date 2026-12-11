defmodule Server.EventPlanning.Application.ListEventsTest do
  use Server.DataCase, async: true

  # Listing events opens a transaction at REPEATABLE READ: see
  # Server.DataCase.setup_sandbox/1.
  @moduletag sandbox_isolation: "REPEATABLE READ"

  import Server.SnowflakeFixture

  alias Server.EventPlanning.Application.CancelEvent
  alias Server.EventPlanning.Application.DeclareInterest
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.ListEvents
  alias Server.EventPlanning.Application.MarkEventsTookPlace
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.EctoParticipationRepository

  @now ~U[2026-12-06 12:00:00Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @reader_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"

  # Each test drafts in a Discord server of its own, so the events other
  # tests draft beside it never show.
  setup do
    {:ok, discord_server_id: unique_snowflake()}
  end

  # An EventId is a UUIDv7, which orders events by the millisecond they
  # were drafted in; two drafted within one millisecond are ordered by its
  # random bits, so the expected order is the IDs', as Postgres sorts a
  # UUID, byte by byte, as its lowercase hex sorts.
  test "lists the published events of the Discord server newest drafted first, with none beyond them",
       %{discord_server_id: discord_server_id} do
    board_games = publish!(discord_server_id, "Board games night")
    picnic = publish!(discord_server_id, "Picnic by the lake")

    expected = %{
      event_ids: newest_first([board_games, picnic]),
      has_older: false,
      has_newer: false
    }

    {:ok, page} = list(discord_server_id, @reader_id, :first)

    assert summary(page) == expected
  end

  # A dropdown takes at most 25 options, one per event of the page.
  test "lists at most 25 events on the first page, the newest drafted, saying older ones lie beyond",
       %{discord_server_id: discord_server_id} do
    limit = 25
    published = for number <- 1..(limit + 1), do: publish!(discord_server_id, "Night #{number}")

    expected = %{
      event_ids: published |> newest_first() |> Enum.take(limit),
      has_older: true,
      has_newer: false
    }

    {:ok, page} = list(discord_server_id, @reader_id, :first)

    assert summary(page) == expected
  end

  # The Older button of a page carries its oldest event.
  test "lists the 25 events right after an EventId, older ones, saying events lie beyond on both sides",
       %{discord_server_id: discord_server_id} do
    limit = 25
    published = for number <- 1..(limit + 5), do: publish!(discord_server_id, "Night #{number}")
    newest_first = newest_first(published)
    cursor = Enum.at(newest_first, 2)

    expected = %{
      event_ids: Enum.slice(newest_first, 3, limit),
      has_older: true,
      has_newer: true
    }

    {:ok, page} = list(discord_server_id, @reader_id, {:older_than, cursor.value})

    assert summary(page) == expected
  end

  # The Newer button of a page carries its newest event; the page it
  # gives is still read newest first.
  test "lists the 25 events right before an EventId, newer ones, newest first, saying events lie beyond on both sides",
       %{discord_server_id: discord_server_id} do
    limit = 25
    published = for number <- 1..(limit + 5), do: publish!(discord_server_id, "Night #{number}")
    newest_first = newest_first(published)
    cursor = Enum.at(newest_first, limit + 2)

    expected = %{
      event_ids: Enum.slice(newest_first, 2, limit),
      has_older: true,
      has_newer: true
    }

    {:ok, page} = list(discord_server_id, @reader_id, {:newer_than, cursor.value})

    assert summary(page) == expected
  end

  test "gives the reader's own participation in each event listed, none where they have none",
       %{discord_server_id: discord_server_id} do
    board_games = publish!(discord_server_id, "Board games night")
    quiz = publish!(discord_server_id, "Quiz night")
    {:ok, interest} = declare(board_games.id.value, @reader_id)
    expected = %{quiz.id => nil, board_games.id => interest}

    {:ok, page} = list(discord_server_id, @reader_id, :first)

    assert Map.new(page.entries, &{&1.event.id, &1.participation}) == expected
  end

  test "leaves out the events of another Discord server", %{discord_server_id: discord_server_id} do
    _elsewhere = publish!(unique_snowflake(), "Board games night")
    expected_event_ids = []

    {:ok, page} = list(discord_server_id, @reader_id, :first)

    assert Enum.map(page.entries, & &1.event.id) == expected_event_ids
  end

  # The list shares its rule with finding events by name, which restates
  # Event.visible_to?/2 in SQL; the two must agree on every status and
  # every Person, a cancelled draft above all, which stays private to its
  # organizers.
  for {label, reader} <- [{"its organizer", @organizer_id}, {"another Person", @reader_id}] do
    test "lists for #{label} exactly the events Event.visible_to?/2 lets them see",
         %{discord_server_id: discord_server_id} do
      reader = unquote(reader)

      events =
        for arrangement <- [:draft, :cancelled_draft, :published, :cancelled, :took_place],
            do: arrange(arrangement, discord_server_id, "Board games #{arrangement}")

      expected_event_ids =
        events
        |> Enum.filter(&Event.visible_to?(&1, PersonId.new!(reader)))
        |> newest_first()

      {:ok, page} = list(discord_server_id, reader, :first)

      assert Enum.map(page.entries, & &1.event.id) == expected_event_ids
    end
  end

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
      CancelEvent.run(EctoEventRepository, %{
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

  defp summary(page),
    do: %{
      event_ids: Enum.map(page.entries, & &1.event.id),
      has_older: page.has_older,
      has_newer: page.has_newer
    }

  defp newest_first(events),
    do: events |> Enum.map(& &1.id) |> Enum.sort_by(& &1.value, :desc)

  defp list(discord_server_id, acting_person_id, page) do
    ListEvents.run(EctoEventRepository, EctoParticipationRepository, %{
      discord_server_id: discord_server_id,
      acting_person_id: acting_person_id,
      page: page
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
