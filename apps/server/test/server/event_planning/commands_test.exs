defmodule Server.EventPlanning.CommandsTest do
  # The commands on a published event, run through the context's public API
  # against the real database, one after the other. Each command is tested
  # on its own elsewhere; here they meet the events the other commands
  # leave behind. A use case added to the context joins `commands/0`, with
  # its `answer/2` and its `decide/2`, so the others meet what it leaves,
  # or `@not_played` with the reason; a test below fails until it does.
  use Server.DataCase, async: true
  use ExUnitProperties

  import Server.SnowflakeFixture

  alias Server.EventPlanning
  alias Server.EventPlanning.Application.ArchiveDueEvents
  alias Server.EventPlanning.Application.BumpDatePolls
  alias Server.EventPlanning.Application.CancelEvent
  alias Server.EventPlanning.Application.CloseDatePoll
  alias Server.EventPlanning.Application.CloseDatePollsAtDeadline
  alias Server.EventPlanning.Application.ConfirmAttendance
  alias Server.EventPlanning.Application.CountParticipations
  alias Server.EventPlanning.Application.DeclareInterest
  alias Server.EventPlanning.Application.DeclineParticipation
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.EventsInBatches
  alias Server.EventPlanning.Application.FindEventsByName
  alias Server.EventPlanning.Application.GetDatePoll
  alias Server.EventPlanning.Application.GetDraftToDraftAgain
  alias Server.EventPlanning.Application.GetEvent
  alias Server.EventPlanning.Application.GetPersonalEventView
  alias Server.EventPlanning.Application.GetRoster
  alias Server.EventPlanning.Application.LatestTimeZone
  alias Server.EventPlanning.Application.ListEvents
  alias Server.EventPlanning.Application.MarkEventsTookPlace
  alias Server.EventPlanning.Application.OpenDatePoll
  alias Server.EventPlanning.Application.PickDate
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.Application.RecordForumPost
  alias Server.EventPlanning.Application.RescheduleEvent
  alias Server.EventPlanning.Application.SetDate
  alias Server.EventPlanning.Application.SetPlace
  alias Server.EventPlanning.Application.StatedDatePoll
  alias Server.EventPlanning.Application.StatedSchedule
  alias Server.EventPlanning.Application.VoteOnDatePoll
  alias Server.EventPlanning.Application.WithdrawParticipation
  alias Server.EventPlanning.Domain.ChannelId
  alias Server.EventPlanning.Domain.DateOption
  alias Server.EventPlanning.Domain.DatePoll
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.Participation
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.Place
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoDatePollRepository
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.EctoParticipationRepository

  @organizer "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @ana "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
  @ben "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"
  @cleo "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5e"
  @dan "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5f"

  # The date an event is published with, and two others to set or to move
  # it to, all later than any run of these tests.
  @published_date "2099-06-12T18:00"
  @saturday "2099-06-13T18:00"
  @sunday "2099-06-14T18:00"
  # 24 hours before the deadline of the poll stated below.
  @bump_instant ~U[2099-06-09 16:00:00Z]
  # Just past the deadline of the poll stated below, every date option of
  # it still ahead.
  @after_the_deadline ~U[2099-06-10 16:00:01Z]
  # Every date above has ended by then.
  @after_every_date ~U[2099-07-01 00:00:00Z]
  # Later than the instant above, at which events are marked as took
  # place, so each of them is due for archiving with no delay.
  @archived_at ~U[2099-07-02 00:00:00Z]

  @stated_poll %{
    options: [%{starts_at_local: @saturday}, %{starts_at_local: @sunday}],
    duration_minutes: 180,
    time_zone: "Europe/Paris",
    deadline_at_local: "2099-06-10T18:00",
    bump_every_day: false
  }

  @every_answer_taken %{
    interest: {:ok, :interested},
    going: {:ok, :going},
    decline: {:ok, :declined},
    withdraw: {:ok, :withdrawn}
  }
  @no_date_to_confirm %{@every_answer_taken | going: {:error, :not_scheduled}}
  @no_answer_taken %{
    interest: {:error, :no_longer_open},
    going: {:error, :no_longer_open},
    decline: {:error, :no_longer_open},
    withdraw: {:error, :no_longer_open}
  }

  # The use cases the property does not play, and why.
  @not_played %{
    DraftEvent => "every event played is drafted with it, before the first command",
    PublishEvent => "every event played is published with it, before the first command",
    EventsInBatches => "what the scheduler's jobs share, run by each of them",
    CountParticipations => "reads only",
    FindEventsByName => "reads only",
    GetDatePoll => "reads only",
    GetDraftToDraftAgain => "reads only",
    GetEvent => "reads only",
    GetPersonalEventView => "reads only",
    GetRoster => "reads only",
    LatestTimeZone => "reads only",
    ListEvents => "reads only"
  }

  # What a member may answer depends on where the event is, not on how it
  # got there: an event whose date was set or moved takes the answers one
  # published with that date does.
  for {label, mode, history, expected} <- [
        {"published with its date", "fixed_date", [], @every_answer_taken},
        {"gauging interest", "call_for_interest", [], @no_date_to_confirm},
        {"picking a date", "call_for_interest", [{:open_poll, @organizer}], @no_date_to_confirm},
        {"whose date poll closed", "call_for_interest",
         [{:open_poll, @organizer}, {:close_poll, @organizer}], @no_date_to_confirm},
        {"whose date was set with no poll", "call_for_interest",
         [{:set_date, @organizer, @saturday}], @every_answer_taken},
        {"whose date was set after a poll", "call_for_interest",
         [
           {:open_poll, @organizer},
           {:close_poll, @organizer},
           {:set_date, @organizer, @saturday}
         ], @every_answer_taken},
        {"whose date was set while its poll was open", "call_for_interest",
         [{:open_poll, @organizer}, {:set_date, @organizer, @saturday}], @every_answer_taken},
        {"whose date was picked from its open poll", "call_for_interest",
         [{:open_poll, @organizer}, {:pick_date, @organizer}], @every_answer_taken},
        {"whose date was picked from its closed poll", "call_for_interest",
         [{:open_poll, @organizer}, {:close_poll, @organizer}, {:pick_date, @organizer}],
         @every_answer_taken},
        {"whose date was auto-accepted at its poll's deadline", "call_for_interest",
         [{:open_auto_accept_poll, @organizer}, {:vote, @ben}, :pass_poll_deadline],
         @every_answer_taken},
        {"whose poll closed with auto-accept on and nobody available", "call_for_interest",
         [{:open_auto_accept_poll, @organizer}, :pass_poll_deadline], @no_date_to_confirm},
        {"rescheduled", "fixed_date", [{:reschedule, @organizer, @saturday}],
         @every_answer_taken},
        {"whose date was set, then rescheduled", "call_for_interest",
         [{:set_date, @organizer, @saturday}, {:reschedule, @organizer, @sunday}],
         @every_answer_taken},
        {"that took place on the date it was moved to", "fixed_date",
         [{:reschedule, @organizer, @saturday}, :take_place], @no_answer_taken},
        {"cancelled after its date was set", "call_for_interest",
         [{:set_date, @organizer, @saturday}, {:cancel, @organizer}], @no_answer_taken}
      ] do
    test "answers Interested, Going, Can't make it and Withdraw on an event #{label}" do
      event_id = publish!(unquote(mode))
      # On the roster before the event's date changed.
      {:ok, :interested} = answer(event_id, {:interest, @ben})
      {:ok, :interested} = answer(event_id, {:interest, @dan})
      play!(event_id, unquote(Macro.escape(history)))

      answers = %{
        interest: answer(event_id, {:interest, @ana}),
        going: answer(event_id, {:going, @ben, :current}),
        decline: answer(event_id, {:decline, @cleo, :current}),
        withdraw: answer(event_id, {:withdraw, @dan})
      }

      assert answers == unquote(Macro.escape(expected))
    end
  end

  # A command left out of the sequences meets none of the events the others
  # leave behind, and nothing else would say so.
  test "plays every use case of the context, or says why not" do
    played = for {_weight, use_case, _command} <- commands(), do: use_case

    unaccounted = use_cases() -- (played ++ Map.keys(@not_played))

    assert unaccounted == [],
           "#{inspect(unaccounted)} must be played with the other commands: add each to " <>
             "commands/0, answer/2 and decide/2, or, when it changes no published event, " <>
             "to @not_played with the reason"
  end

  # With nothing racing a command, the store has no reason of its own to
  # refuse what the domain accepted from the event it just read. Whatever
  # the commands before it did, each one answers what the domain decides,
  # and none raises.
  property "answers every command as the domain decides it, in whatever order the commands come" do
    check all mode <- member_of(["fixed_date", "call_for_interest"]),
              commands <- list_of(command(), min_length: 1, max_length: 20),
              max_runs: 60 do
      event_id = publish!(mode)

      {decided, answered} =
        commands |> Enum.map(&{decide(event_id, &1), answer(event_id, &1)}) |> Enum.unzip()

      assert Enum.zip(commands, answered) == Enum.zip(commands, decided)
    end
  end

  # The commands the property plays: how often each comes, the use case that
  # runs it, and what it is played with. Ending an event for good is rare, so
  # most sequences go on for long.
  defp commands do
    [
      {4, DeclareInterest, tuple({constant(:interest), member()})},
      {3, ConfirmAttendance, tuple({constant(:going), member(), button()})},
      {3, DeclineParticipation, tuple({constant(:decline), member(), button()})},
      {3, WithdrawParticipation, tuple({constant(:withdraw), member()})},
      {3, VoteOnDatePoll, tuple({constant(:vote), member()})},
      {2, OpenDatePoll, tuple({constant(:open_poll), organizer()})},
      {2, OpenDatePoll, tuple({constant(:open_auto_accept_poll), organizer()})},
      {1, CloseDatePoll, tuple({constant(:close_poll), organizer()})},
      {2, PickDate, tuple({constant(:pick_date), organizer()})},
      {3, SetDate, tuple({constant(:set_date), organizer(), starts_at_local()})},
      {3, RescheduleEvent, tuple({constant(:reschedule), organizer(), starts_at_local()})},
      {1, SetPlace, tuple({constant(:set_place), organizer()})},
      {1, CancelEvent, tuple({constant(:cancel), organizer()})},
      {1, RecordForumPost, tuple({constant(:record_forum_post), post_id()})},
      {2, BumpDatePolls, constant(:pass_bump_instant)},
      {1, CloseDatePollsAtDeadline, constant(:pass_poll_deadline)},
      {1, MarkEventsTookPlace, constant(:take_place)},
      {1, ArchiveDueEvents, constant(:archive)}
    ]
  end

  defp command,
    do: frequency(for {weight, _use_case, command} <- commands(), do: {weight, command})

  # The use cases of the context, its scheduler's jobs included: the
  # modules of its application layer with a `run`.
  defp use_cases do
    {:ok, modules} = :application.get_key(:janus_server, :modules)

    for module <- modules,
        String.starts_with?(Atom.to_string(module), "Elixir.Server.EventPlanning.Application."),
        Keyword.has_key?(module.__info__(:functions), :run),
        do: module
  end

  # Two members, so each one's answers follow one another.
  defp member, do: member_of([@ana, @ben])

  # Mostly the event's organizer, at times a member, whom it refuses.
  defp organizer, do: frequency([{6, constant(@organizer)}, {1, constant(@ana)}])

  defp starts_at_local, do: member_of([@published_date, @saturday, @sunday])

  # Two posts, so one may be recorded over the other, which is refused.
  defp post_id, do: member_of(["1100000000000000002", "1100000000000000003"])

  # The button an answer comes from: one drawn for the date the event has
  # now, one drawn for a date it no longer has, or one with no number.
  defp button,
    do: frequency([{4, constant(:current)}, {1, constant(:older)}, {1, constant(:none)}])

  # The commands that bring the event where a test needs it, each taken.
  defp play!(event_id, commands),
    do: Enum.each(commands, &({:ok, _status} = answer(event_id, &1)))

  # What the public API answers the command with: the status it leaves the
  # event, the participation or the poll in, or why it was refused.
  defp answer(event_id, {:interest, person_id}),
    do: event_id |> by(person_id) |> EventPlanning.declare_interest() |> outcome()

  defp answer(event_id, {:going, person_id, button}),
    do:
      event_id
      |> from_button(person_id, button)
      |> EventPlanning.confirm_attendance()
      |> outcome()

  defp answer(event_id, {:decline, person_id, button}),
    do:
      event_id
      |> from_button(person_id, button)
      |> EventPlanning.decline_participation()
      |> outcome()

  defp answer(event_id, {:withdraw, person_id}),
    do: event_id |> by(person_id) |> EventPlanning.withdraw_participation() |> outcome()

  defp answer(event_id, {:vote, person_id}) do
    input = Map.put(by(event_id, person_id), :answers, answers(person_id, current_poll(event_id)))
    input |> EventPlanning.vote_on_date_poll() |> voted()
  end

  defp answer(event_id, {:open_poll, person_id}),
    do:
      event_id
      |> by(person_id)
      |> Map.put(:poll, @stated_poll)
      |> EventPlanning.open_date_poll()
      |> outcome()

  defp answer(event_id, {:open_auto_accept_poll, person_id}),
    do:
      event_id
      |> by(person_id)
      |> Map.put(:poll, Map.put(@stated_poll, :auto_accept, true))
      |> EventPlanning.open_date_poll()
      |> outcome()

  defp answer(event_id, {:close_poll, person_id}) do
    input = Map.put(by(event_id, person_id), :date_poll_id, poll_id(current_poll(event_id)))
    input |> EventPlanning.close_date_poll() |> closed()
  end

  defp answer(event_id, {:pick_date, person_id}),
    do:
      event_id
      |> by(person_id)
      |> Map.put(:option_id, last_option_id(current_poll(event_id)))
      |> EventPlanning.pick_date()
      |> outcome()

  defp answer(event_id, {:set_date, person_id, starts_at_local}),
    do:
      event_id
      |> by(person_id)
      |> Map.put(:schedule, stated_schedule(starts_at_local))
      |> EventPlanning.set_date()
      |> outcome()

  defp answer(event_id, {:reschedule, person_id, starts_at_local}),
    do:
      event_id
      |> by(person_id)
      |> Map.put(:schedule, stated_schedule(starts_at_local))
      |> EventPlanning.reschedule_event()
      |> outcome()

  defp answer(event_id, {:set_place, person_id}),
    do:
      event_id
      |> by(person_id)
      |> Map.put(:place, "The north shore")
      |> EventPlanning.set_place()
      |> outcome()

  defp answer(event_id, {:cancel, person_id}),
    do: event_id |> by(person_id) |> EventPlanning.cancel_event() |> outcome()

  # The scheduler's job, which answers nobody: what it left the event in.
  defp answer(event_id, :take_place) do
    %{failed: [], stopped_by: nil} =
      MarkEventsTookPlace.run(EctoEventRepository, @after_every_date, 100)

    {:ok, event(event_id).status}
  end

  defp answer(event_id, {:record_forum_post, post_id}),
    do: %{event_id: event_id, post_id: post_id} |> EventPlanning.record_forum_post() |> outcome()

  # The scheduler's job too: the bump instant the event's poll was last
  # bumped for.
  defp answer(event_id, :pass_bump_instant) do
    %{failed: [], stopped_by: nil} = BumpDatePolls.run(EctoDatePollRepository, @bump_instant, 100)
    {:ok, last_bump_at(current_poll(event_id))}
  end

  # The scheduler's job too: what it left the event and its poll in.
  defp answer(event_id, :pass_poll_deadline) do
    %{failed: [], stopped_by: nil} =
      CloseDatePollsAtDeadline.run(
        EctoEventRepository,
        EctoDatePollRepository,
        EctoParticipationRepository,
        @after_the_deadline,
        100
      )

    {:ok, {event(event_id).status, poll_status(current_poll(event_id))}}
  end

  defp answer(event_id, :archive) do
    %{failed: [], stopped_by: nil} =
      ArchiveDueEvents.run(EctoEventRepository, @archived_at, 0, 100)

    {:ok, event(event_id).status}
  end

  # What the domain decides of the command, from the event, the
  # participation and the poll as they are stored now.
  defp decide(event_id, {:interest, person_id}),
    do:
      event_id
      |> event()
      |> Participation.declare_interest(
        PersonId.new!(person_id),
        participation(event_id, person_id)
      )
      |> outcome()

  defp decide(event_id, {:going, person_id, button}) do
    event = event(event_id)

    event
    |> Participation.confirm_attendance(
      PersonId.new!(person_id),
      participation(event_id, person_id),
      seen_schedule_event_version: number(event, button)
    )
    |> outcome()
  end

  defp decide(event_id, {:decline, person_id, button}) do
    event = event(event_id)

    event
    |> Participation.decline_participation(
      PersonId.new!(person_id),
      participation(event_id, person_id),
      seen_schedule_event_version: number(event, button)
    )
    |> outcome()
  end

  defp decide(event_id, {:withdraw, person_id}),
    do:
      event_id
      |> event()
      |> Participation.withdraw_participation(
        PersonId.new!(person_id),
        participation(event_id, person_id)
      )
      |> outcome()

  defp decide(event_id, {:vote, person_id}) do
    poll = current_poll(event_id)

    event_id
    |> event()
    |> DatePoll.vote(
      poll,
      participation(event_id, person_id),
      PersonId.new!(person_id),
      answers(person_id, poll)
    )
    |> voted()
  end

  defp decide(event_id, {:open_poll, person_id}) do
    event = event(event_id)

    case Event.open_date_poll(
           event,
           new_poll(event.id),
           PersonId.new!(person_id),
           current_poll(event_id)
         ) do
      {:ok, _picking, _recorded} -> {:ok, :open}
      {:error, reason} -> {:error, reason}
    end
  end

  # The setting decides nothing of whether the event takes the poll.
  defp decide(event_id, {:open_auto_accept_poll, person_id}),
    do: decide(event_id, {:open_poll, person_id})

  defp decide(event_id, {:close_poll, person_id}) do
    poll = current_poll(event_id)

    event_id
    |> event()
    |> DatePoll.close_early(poll, poll_id(poll), PersonId.new!(person_id))
    |> closed()
  end

  defp decide(event_id, {:pick_date, person_id}) do
    poll = current_poll(event_id)

    case event_id
         |> event()
         |> Event.pick_date(
           poll,
           last_option_id(poll),
           PersonId.new!(person_id),
           DateTime.utc_now()
         ) do
      {:ok, scheduled, _poll, _recorded} -> {:ok, scheduled.status}
      {:error, reason} -> {:error, reason}
    end
  end

  defp decide(event_id, {:set_date, person_id, starts_at_local}),
    do:
      event_id
      |> event()
      |> Event.set_date(schedule(starts_at_local), PersonId.new!(person_id))
      |> outcome()

  defp decide(event_id, {:reschedule, person_id, starts_at_local}) do
    event = event(event_id)

    going =
      for %Participation{status: :going, person_id: id} <-
            EctoParticipationRepository.roster(event.id),
          do: id

    event
    |> Event.reschedule(schedule(starts_at_local), PersonId.new!(person_id), going)
    |> outcome()
  end

  defp decide(event_id, {:set_place, person_id}) do
    {:ok, place} = Place.new("The north shore")
    event_id |> event() |> Event.set_place(place, PersonId.new!(person_id)) |> outcome()
  end

  defp decide(event_id, {:cancel, person_id}),
    do: event_id |> event() |> Event.cancel(PersonId.new!(person_id)) |> outcome()

  defp decide(event_id, :take_place) do
    event = event(event_id)

    case Event.mark_took_place(event, @after_every_date) do
      {:ok, took_place, _recorded} -> {:ok, took_place.status}
      {:error, :not_scheduled} -> {:ok, event.status}
    end
  end

  defp decide(event_id, {:record_forum_post, post_id}),
    do: event_id |> event() |> Event.record_forum_post(ChannelId.new!(post_id)) |> outcome()

  # The job reads only the polls of events that still pick a date.
  defp decide(event_id, :pass_bump_instant) do
    poll = current_poll(event_id)

    with %DatePoll{} <- poll,
         :picking_a_date <- event(event_id).status,
         {:ok, bumped, _recorded} <- DatePoll.bump(poll, @bump_instant) do
      {:ok, bumped.last_bump_at}
    else
      _nothing_to_bump -> {:ok, last_bump_at(poll)}
    end
  end

  # As above: only the polls of events that still pick a date.
  defp decide(event_id, :pass_poll_deadline) do
    event = event(event_id)
    poll = current_poll(event_id)
    roster = Enum.map(EctoParticipationRepository.roster(event.id), & &1.person_id)

    with %DatePoll{} <- poll,
         {:ok, closed, _closes} <- DatePoll.close_at_deadline(poll, @after_the_deadline) do
      case Event.auto_accept(event, closed, roster, @after_the_deadline) do
        {:ok, scheduled, chosen, _recorded} -> {:ok, {scheduled.status, chosen.status}}
        :none -> {:ok, {event.status, closed.status}}
        {:error, :not_picking_a_date} -> {:ok, {event.status, poll_status(poll)}}
      end
    else
      _nothing_to_close -> {:ok, {event.status, poll_status(poll)}}
    end
  end

  defp decide(event_id, :archive) do
    event = event(event_id)

    case Event.archive(event, @archived_at, 0) do
      {:ok, archived, _recorded} -> {:ok, archived.status}
      {:error, :not_took_place} -> {:ok, event.status}
    end
  end

  defp outcome({:ok, %{status: status}}), do: {:ok, status}
  defp outcome({:ok, %{status: status}, _recorded}), do: {:ok, status}
  defp outcome({:error, reason}), do: {:error, reason}

  # A vote answers the poll with its tally, the domain the ballot cast.
  defp voted({:error, reason}), do: {:error, reason}
  defp voted(_taken), do: {:ok, :voted}

  # An early close answers the poll with its tally, the domain the poll.
  defp closed({:error, reason}), do: {:error, reason}
  defp closed(_closed), do: {:ok, :closed}

  defp by(event_id, person_id), do: %{event_id: event_id, acting_person_id: person_id}

  defp from_button(event_id, person_id, button),
    do:
      event_id
      |> by(person_id)
      |> Map.put(:expected_schedule_event_version, number(event(event_id), button))

  # The number on the button: the first Event version is the draft's, so no
  # date was ever set by it.
  defp number(event, :current), do: event.schedule_event_version
  defp number(_event, :older), do: 1
  defp number(_event, :none), do: nil

  defp event(event_id) do
    {:ok, event} = EventPlanning.get_event(by(event_id, @organizer))
    event
  end

  defp participation(event_id, person_id) do
    case EctoParticipationRepository.fetch(event(event_id).id, PersonId.new!(person_id)) do
      {:ok, participation} -> participation
      {:error, :not_found} -> nil
    end
  end

  defp current_poll(event_id) do
    case EctoDatePollRepository.current(event(event_id).id) do
      {:ok, poll} -> poll
      {:error, :not_found} -> nil
    end
  end

  defp poll_status(nil), do: :no_poll
  defp poll_status(%DatePoll{status: status}), do: status

  # With no poll, the ID of one the event never had.
  defp poll_id(nil), do: "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a60"
  defp poll_id(%DatePoll{id: id}), do: id.value

  # With no poll, the ID of a date option no poll ever had.
  defp last_option_id(nil), do: "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a61"
  defp last_option_id(%DatePoll{options: options}), do: List.last(options).id.value

  # Ben is available for the last date option alone, which leads once he
  # votes, and everyone else for them all.
  defp answers(_person_id, nil), do: []

  defp answers(person_id, %DatePoll{options: options}) do
    last = List.last(options)

    for option <- options do
      answer = if person_id == @ben and option != last, do: :no, else: :yes
      %{option_id: option.id.value, answer: answer}
    end
  end

  defp last_bump_at(nil), do: nil
  defp last_bump_at(%DatePoll{last_bump_at: last_bump_at}), do: last_bump_at

  defp new_poll(event_id) do
    now = DateTime.utc_now()
    {:ok, stated} = StatedDatePoll.parse(@stated_poll, now)

    options =
      Enum.map(
        stated.starts,
        &%DateOption{id: EctoDatePollRepository.next_option_id(), starts_at: &1}
      )

    {:ok, poll} =
      stated
      |> Map.take([:duration, :time_zone, :deadline_at, :bump_every_day])
      |> Map.merge(%{id: EctoDatePollRepository.next_id(), event_id: event_id, options: options})
      |> DatePoll.open(now)

    poll
  end

  defp schedule(starts_at_local) do
    {:ok, schedule} = StatedSchedule.parse(stated_schedule(starts_at_local), DateTime.utc_now())
    schedule
  end

  defp stated_schedule(starts_at_local),
    do: %{starts_at_local: starts_at_local, time_zone: "Europe/Paris", duration_minutes: 180}

  # An event drafted in `mode` and published by its organizer.
  defp publish!(mode) do
    {:ok, draft, :drafted} =
      EventPlanning.draft_event(
        %{
          acting_person_id: @organizer,
          idempotency_key: "discord-interaction:" <> unique_snowflake(),
          discord_server_id: "1100000000000000001",
          title: "Picnic by the lake",
          description: "Bring something to share.",
          mode: mode,
          schedule: stated_schedule(@published_date)
        },
        ForumChannelsStubs.WithForum
      )

    {:ok, _published} =
      EventPlanning.publish_event(by(draft.id.value, @organizer), ForumChannelsStubs.WithForum)

    draft.id.value
  end
end
