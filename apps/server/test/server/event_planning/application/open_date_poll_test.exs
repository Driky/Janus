defmodule Server.EventPlanning.Application.OpenDatePollTest do
  use Server.DataCase, async: true

  import Ecto.Query
  import Server.SnowflakeFixture

  alias Server.DomainEvents.OutboxRow
  alias Server.EventPlanning.Application.CancelEvent
  alias Server.EventPlanning.Application.CloseDatePollsAtDeadline
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.OpenDatePoll
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoDatePollRepository
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.EctoParticipationRepository
  alias Server.EventPlanning.LateDatePollRepository
  alias Server.EventPlanning.OlderServer

  @now ~U[2026-12-06 12:00:00Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @other_person_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"
  @discord_server_id "1100000000000000001"
  # Two evenings by the lake in Paris (summer time, two hours ahead of
  # UTC), typed latest first, voted on until the Wednesday before.
  @stated_poll %{
    options: [%{starts_at_local: "2027-06-13T18:00"}, %{starts_at_local: "2027-06-12T18:00"}],
    duration_minutes: 180,
    time_zone: "Europe/Paris",
    deadline_at_local: "2027-06-09T18:00",
    bump_every_day: false
  }
  @saturday ~U[2027-06-12 16:00:00Z]
  @sunday ~U[2027-06-13 16:00:00Z]
  @deadline ~U[2027-06-09 16:00:00Z]
  @after_the_deadline ~U[2027-06-09 16:00:01Z]
  @batch_size 100

  # The poll, the event's status and the domain event commit together, so
  # the bot draws the post of an event that picks a date. The poll keeps
  # the bump setting its organizer chose.
  for bump_every_day <- [false, true] do
    test "opens a poll on a call for interest for its organizer, with bump every day #{bump_every_day}: the event picks a date with no schedule, and DatePollOpened is recorded" do
      event = publish_call_for_interest!()
      event_id = event.id.value
      stated = %{@stated_poll | bump_every_day: unquote(bump_every_day)}

      {:ok, poll} = open(event_id, @organizer_id, stated)

      expected_recorded = [
        {"DatePollOpened",
         %{"event_id" => event_id, "date_poll_id" => poll.id.value, "person_id" => @organizer_id}}
      ]

      assert {poll.status, Enum.map(poll.options, & &1.starts_at), poll.deadline_at,
              poll.duration.minutes, poll.time_zone.name, poll.bump_every_day, poll.opened_at,
              stored(event), EctoDatePollRepository.current(event.id), recorded("DatePollOpened")} ==
               {:open, [@saturday, @sunday], @deadline, 180, "Europe/Paris",
                unquote(bump_every_day), @now, {:picking_a_date, nil}, {:ok, poll},
                expected_recorded}
    end
  end

  # Off unless the organizer chose it: the date is theirs to pick.
  for {label, stated_setting, kept} <- [
        {"stated off", %{auto_accept: false}, false},
        {"stated on", %{auto_accept: true}, true},
        {"left out", %{}, false}
      ] do
    test "keeps whether the clear leader is auto-accepted, #{label}" do
      event = publish_call_for_interest!()
      stated = Map.merge(@stated_poll, unquote(Macro.escape(stated_setting)))

      {:ok, opened} = open(event.id.value, @organizer_id, stated)

      {:ok, stored} = EctoDatePollRepository.current(event.id)
      assert {opened.auto_accept, stored.auto_accept} == {unquote(kept), unquote(kept)}
    end
  end

  # The refusal is said of the field it names: a deadline is no start.
  test "refuses a deadline at a time the zone's clocks skip in the deadline's words" do
    no_event_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
    stated = %{@stated_poll | deadline_at_local: "2027-03-28T02:30"}

    assert open(no_event_id, @organizer_id, stated) ==
             {:error,
              {:invalid, [:deadline_at_local],
               "the deadline does not exist in #{@stated_poll.time_zone}: its clocks skip that time that day"}}
  end

  test "refuses a date option at a time the zone's clocks skip in the date option's words" do
    no_event_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"

    stated = %{
      @stated_poll
      | options: [%{starts_at_local: "2027-03-28T02:30"}, %{starts_at_local: "2027-06-12T18:00"}]
    }

    assert open(no_event_id, @organizer_id, stated) ==
             {:error,
              {:invalid, [:options, 0, :starts_at_local],
               "the date option does not exist in #{@stated_poll.time_zone}: its clocks skip that time that day"}}
  end

  # The poll follows its rules field by field, named as the request names
  # them, whatever the event: checked first, even for an event nobody has.
  for {label, change, field_path} <- [
        {"a single date option", %{options: [%{starts_at_local: "2027-06-12T18:00"}]},
         [:options]},
        {"a date option on a day the calendar does not have",
         %{
           options: [
             %{starts_at_local: "2027-06-12T18:00"},
             %{starts_at_local: "2027-02-30T18:00"}
           ]
         }, [:options, 1, :starts_at_local]},
        {"a date option at a time the zone's clocks skip",
         %{
           options: [
             %{starts_at_local: "2027-03-28T02:30"},
             %{starts_at_local: "2027-06-12T18:00"}
           ]
         }, [:options, 0, :starts_at_local]},
        {"a date option before the current instant",
         %{
           options: [
             %{starts_at_local: "2027-06-12T18:00"},
             %{starts_at_local: "2026-12-06T12:59"}
           ]
         }, [:options, 1, :starts_at_local]},
        {"the same date option twice",
         %{
           options: [
             %{starts_at_local: "2027-06-12T18:00"},
             %{starts_at_local: "2027-06-12T18:00"}
           ]
         }, [:options, 1, :starts_at_local]},
        {"a time zone the server does not know", %{time_zone: "Mars/Olympus"}, [:time_zone]},
        {"a duration out of bounds", %{duration_minutes: 43_201}, [:duration_minutes]},
        {"a deadline on a day the calendar does not have",
         %{deadline_at_local: "2027-02-30T18:00"}, [:deadline_at_local]},
        {"a deadline before the current instant", %{deadline_at_local: "2026-12-06T12:59"},
         [:deadline_at_local]},
        {"a deadline that is not before the earliest date option",
         %{deadline_at_local: "2027-06-12T18:00"}, [:deadline_at_local]}
      ] do
    test "refuses #{label}, naming the field, and opens no poll" do
      no_event_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
      stated = Map.merge(@stated_poll, unquote(Macro.escape(change)))

      {:error, {:invalid, field_path, _message}} = open(no_event_id, @organizer_id, stated)

      assert {field_path, recorded("DatePollOpened")} == {unquote(field_path), []}
    end
  end

  # A draft is private to its organizers: telling it apart from a missing
  # event would reveal it, as for setting the date.
  test "finds no event for a Person who does not organize the draft, and opens no poll" do
    draft = draft!("call_for_interest")

    result = open(draft.id.value, @other_person_id, @stated_poll)

    assert {result, recorded("DatePollOpened")} == {{:error, :not_found}, []}
  end

  # The API spec takes any UUID, and EventIds are UUIDv7s only.
  for {label, event_id} <- [
        {"no event has", "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"},
        {"is a UUID of another version, which no event has",
         "0193a3b4-7c1e-4d2f-8a9b-0c1d2e3f4a5c"}
      ] do
    test "finds no event to open a poll on under an ID #{label}" do
      assert open(unquote(event_id), @organizer_id, @stated_poll) == {:error, :not_found}
    end
  end

  # Every reader sees a published event, but only its organizers open a
  # poll on it, whatever their role in its Discord server.
  test "refuses to open a poll on a published event for a Person who does not organize it, recording nothing" do
    event = publish_call_for_interest!()

    result = open(event.id.value, @other_person_id, @stated_poll)

    assert {result, stored(event), recorded("DatePollOpened")} ==
             {{:error, :not_an_organizer}, {:gauging_interest, @saturday}, []}
  end

  # Only a published event whose date is not fixed yet takes a poll.
  for {label, kind, refusal} <- [
        {"its organizer's draft", :draft, :not_published},
        {"a published fixed date, scheduled already", :fixed_date, :already_scheduled}
      ] do
    test "refuses to open a poll on #{label}, recording nothing" do
      event = event!(unquote(kind))

      result = open(event.id.value, @organizer_id, @stated_poll)

      assert {result, recorded("DatePollOpened")} == {{:error, unquote(refusal)}, []}
    end
  end

  # An event has one open poll at most: its organizers close the current
  # one before they open another.
  test "refuses a second poll while the event's poll is open, keeping the first as its current poll" do
    event = publish_call_for_interest!()
    {:ok, first} = open(event.id.value, @organizer_id, @stated_poll)

    result = open(event.id.value, @organizer_id, @stated_poll)

    assert {result, EctoDatePollRepository.current(event.id), length(recorded("DatePollOpened"))} ==
             {{:error, :poll_already_open}, {:ok, first}, 1}
  end

  # Another opening, or a cancel, commits between this opening's read of
  # the event, still gauging interest, and its write, which the repository
  # then refuses: the event read again is refused as an opening made
  # after it would be, and the other write is never overwritten. Of two
  # submissions at once, one records DatePollOpened.
  for {label, competing_write, refusal, status} <- [
        {"a cancel", :cancel, :already_cancelled, :cancelled},
        {"another opening", :open, :poll_already_open, :picking_a_date}
      ] do
    test "refuses an opening that #{label} overtook, recording no DatePollOpened of it" do
      event = publish_call_for_interest!()
      event_id = event.id.value
      competing_write = unquote(competing_write)

      LateDatePollRepository.compete_before_open(fn -> compete(competing_write, event_id) end)

      result =
        OpenDatePoll.run(
          EctoEventRepository,
          LateDatePollRepository,
          %{event_id: event_id, acting_person_id: @organizer_id, poll: @stated_poll},
          @now
        )

      assert {result, elem(stored(event), 0), length(recorded("DatePollOpened"))} ==
               {{:error, unquote(refusal)}, unquote(status), competing_events(competing_write)}
    end
  end

  # An opening takes its poll's ID before the event's lock: while it waits,
  # another one opens a poll with a later ID, which closes. The poll it
  # opens then is the one opened last, and everyone reads it as such.
  test "makes the poll of an opening that another one, closed since, overtook the event's current poll" do
    event = publish_call_for_interest!()

    LateDatePollRepository.compete_before_open(fn ->
      {:ok, _overtaking} = open(event.id.value, @organizer_id, @stated_poll)
      close_at_deadline!()
    end)

    {:ok, poll} = open(event.id.value, @organizer_id, @stated_poll, LateDatePollRepository)

    assert {poll.status, EctoDatePollRepository.current(event.id),
            length(recorded("DatePollOpened"))} == {:open, {:ok, poll}, 2}
  end

  # The last poll was opened by a server whose clock is ahead, or before
  # this one's stepped back: no new ID comes after that poll's until the
  # clock has caught up.
  @tag timeout: 5_000
  test "gives up an opening whose IDs all come before the last poll's, recording nothing" do
    event = publish_call_for_interest!()
    {:ok, closed} = open(event.id.value, @organizer_id, @stated_poll)
    close_at_deadline!()
    LateDatePollRepository.put_clock_behind()

    result = open(event.id.value, @organizer_id, @stated_poll, LateDatePollRepository)

    {:ok, current} = EctoDatePollRepository.current(event.id)

    assert {result, current.id, current.status, length(recorded("DatePollOpened"))} ==
             {{:error, :overtaken}, closed.id, :closed, 1}
  end

  # An older server can leave a poll open behind the event's current one,
  # closed: the store alone meets it.
  test "refuses an opening while a poll an older server left open behind the current one is, recording nothing" do
    event = publish_call_for_interest!()
    event_id = event.id.value
    {:ok, behind} = open(event_id, @organizer_id, @stated_poll)
    close_at_deadline!()
    {:ok, _current} = open(event_id, @organizer_id, @stated_poll)
    close_at_deadline!()
    OlderServer.leave_open!(behind)

    result = open(event_id, @organizer_id, @stated_poll)

    assert {result, length(recorded("DatePollOpened"))} == {{:error, :poll_already_open}, 2}
  end

  defp close_at_deadline! do
    %{closed: 1} =
      CloseDatePollsAtDeadline.run(
        EctoEventRepository,
        EctoDatePollRepository,
        EctoParticipationRepository,
        @after_the_deadline,
        @batch_size
      )
  end

  defp compete(:cancel, event_id),
    do:
      CancelEvent.run(EctoEventRepository, EctoDatePollRepository, %{
        event_id: event_id,
        acting_person_id: @organizer_id
      })

  defp compete(:open, event_id), do: open(event_id, @organizer_id, @stated_poll)

  # How many DatePollOpened the competing write recorded.
  defp competing_events(:cancel), do: 0
  defp competing_events(:open), do: 1

  defp open(event_id, acting_person_id, stated_poll, polls \\ EctoDatePollRepository),
    do:
      OpenDatePoll.run(
        EctoEventRepository,
        polls,
        %{event_id: event_id, acting_person_id: acting_person_id, poll: stated_poll},
        @now
      )

  defp stored(event) do
    {:ok, stored} = EctoEventRepository.fetch(event.id)
    {stored.status, stored.schedule && stored.schedule.starts_at}
  end

  defp recorded(type),
    do:
      Repo.all(
        from row in OutboxRow,
          where: row.type == ^type,
          order_by: [row.transaction_id, row.sequence],
          select: {row.type, row.payload}
      )

  defp publish_call_for_interest!, do: publish!(draft!("call_for_interest"))

  defp event!(:draft), do: draft!("call_for_interest")
  defp event!(:fixed_date), do: publish!(draft!("fixed_date"))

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

  # A draft in `mode`, with a tentative date for a call for interest:
  # 18:00 in Paris on June 12, 2027, for 180 minutes.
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
