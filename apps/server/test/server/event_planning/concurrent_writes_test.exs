defmodule Server.EventPlanning.ConcurrentWritesTest do
  # Each publish or record must commit on a connection of its own, as in production,
  # so this test runs outside the SQL sandbox, against real Postgres, and
  # deletes what it stored. Not async: the sandbox mode is global while it
  # runs, and ExUnit runs sync tests after async ones.
  use ExUnit.Case, async: false

  import Ecto.Query

  alias Ecto.Adapters.SQL.Sandbox
  alias Server.DomainEvents.OutboxRow
  alias Server.EventPlanning.Application.ArchiveDueEvents
  alias Server.EventPlanning.Application.BumpDatePolls
  alias Server.EventPlanning.Application.CancelEvent
  alias Server.EventPlanning.Application.CloseDatePoll
  alias Server.EventPlanning.Application.CloseDatePollsAtDeadline
  alias Server.EventPlanning.Application.ConfirmAttendance
  alias Server.EventPlanning.Application.DeclareInterest
  alias Server.EventPlanning.Application.DeclineParticipation
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.GetDatePoll
  alias Server.EventPlanning.Application.MarkEventsTookPlace
  alias Server.EventPlanning.Application.OpenDatePoll
  alias Server.EventPlanning.Application.PickDate
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.Application.RecordForumPost
  alias Server.EventPlanning.Application.RescheduleEvent
  alias Server.EventPlanning.Application.SetDate
  alias Server.EventPlanning.Application.VoteOnDatePoll
  alias Server.EventPlanning.Application.WithdrawParticipation
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.BallotAnswerRecord
  alias Server.EventPlanning.Infrastructure.BallotRecord
  alias Server.EventPlanning.Infrastructure.DateOptionRecord
  alias Server.EventPlanning.Infrastructure.DatePollRecord
  alias Server.EventPlanning.Infrastructure.DraftRequestRecord
  alias Server.EventPlanning.Infrastructure.EctoDatePollRepository
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.EctoParticipationRepository
  alias Server.EventPlanning.Infrastructure.EventRecord
  alias Server.EventPlanning.Infrastructure.ParticipationRecord
  alias Server.Repo

  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a99"

  setup do
    Sandbox.mode(Repo, :auto)
    on_exit(fn -> Sandbox.mode(Repo, :manual) end)
  end

  # Two clicks on Publish at once, or the bot and the web app: every
  # publish reads a draft, but the stored event changes from a draft once
  # only, so one succeeds, the others are refused, and one EventPublished
  # is recorded.
  test "publishes of one draft at once publish it once and record one EventPublished" do
    publishes = 10
    event_id = draft!()
    on_exit(fn -> delete_stored(event_id) end)
    input = %{event_id: event_id, acting_person_id: @organizer_id}
    expected_results = %{ok: 1, not_a_draft: publishes - 1}
    expected_published = [{"EventPublished", %{"event_id" => event_id}}]

    results =
      1..publishes
      |> Enum.map(fn _n ->
        Task.async(fn ->
          PublishEvent.run(
            EctoEventRepository,
            ForumChannelsStubs.WithForum,
            input,
            DateTime.utc_now()
          )
        end)
      end)
      |> Task.await_many()

    tally =
      Enum.frequencies_by(results, fn
        {:ok, _published} -> :ok
        {:error, reason} -> reason
      end)

    published =
      Repo.all(
        from row in OutboxRow,
          where:
            row.type == "EventPublished" and fragment("?->>'event_id'", row.payload) == ^event_id,
          select: {row.type, row.payload}
      )

    assert {tally, published} == {expected_results, expected_published}
  end

  # Two bots that each created a post during an overlapping deploy record
  # theirs at once: the first stored wins, and every other is told so,
  # never answered as if its post had won.
  test "records of different posts at once keep one post and tell every other that another won" do
    posts = for n <- 1..10, do: Integer.to_string(1_578_694_137_836_732_500 + n)
    event_id = draft!()
    on_exit(fn -> delete_stored(event_id) end)
    input = %{event_id: event_id, acting_person_id: @organizer_id}

    {:ok, _published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        input,
        DateTime.utc_now()
      )

    results =
      posts
      |> Enum.map(fn post_id ->
        Task.async(fn ->
          {post_id,
           RecordForumPost.run(EctoEventRepository, %{event_id: event_id, post_id: post_id})}
        end)
      end)
      |> Task.await_many()

    winners = for {post_id, {:ok, _event}} <- results, do: post_id
    losers = for {_post_id, {:error, :another_post_recorded}} <- results, do: :lost

    stored_post_id =
      Repo.one(
        from event in EventRecord, where: event.id == ^event_id, select: event.forum_post_id
      )

    assert {winners, length(losers)} == {[stored_post_id], length(posts) - 1}
  end

  # A Person clicking Interested twice at once, or the bot and the web app:
  # each declaration finds no participation, but the event and the Person
  # have one row at most, so one is stored, one InterestDeclared and one
  # RosterChanged recorded, in that order, and every declaration is
  # answered with the Person Interested.
  test "declarations of interest of one Person at once store one participation and record one InterestDeclared and one RosterChanged" do
    declarations = 10
    person_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a98"
    event_id = draft!()
    on_exit(fn -> delete_stored(event_id) end)

    {:ok, _published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{event_id: event_id, acting_person_id: @organizer_id},
        DateTime.utc_now()
      )

    input = %{event_id: event_id, acting_person_id: person_id}
    expected_results = %{interested: declarations}
    expected_stored = 1

    expected_recorded = [
      {"InterestDeclared", %{"event_id" => event_id, "person_id" => person_id}},
      {"RosterChanged", %{"event_id" => event_id}}
    ]

    results =
      1..declarations
      |> Enum.map(fn _n ->
        Task.async(fn ->
          DeclareInterest.run(EctoEventRepository, EctoParticipationRepository, input)
        end)
      end)
      |> Task.await_many()

    tally =
      Enum.frequencies_by(results, fn
        {:ok, participation} -> participation.status
        {:error, reason} -> reason
      end)

    stored =
      Repo.aggregate(
        from(participation in ParticipationRecord, where: participation.event_id == ^event_id),
        :count
      )

    recorded =
      Repo.all(
        from row in OutboxRow,
          where:
            row.type in ["InterestDeclared", "RosterChanged"] and
              fragment("?->>'event_id'", row.payload) == ^event_id,
          order_by: [row.transaction_id, row.sequence],
          select: {row.type, row.payload}
      )

    assert {tally, stored, recorded} == {expected_results, expected_stored, expected_recorded}
  end

  # Different Persons clicking Interested on one event at once: each
  # command checks the event and advances its Event version in one
  # statement, under the row's lock, so they take turns rather than wait
  # on each other in a circle, and every one stores. Each takes its two
  # versions after the last one committed, so the versions count every
  # domain event, and each command's InterestDeclared and RosterChanged
  # are consecutive.
  test "declarations of interest of different Persons at once all store, each taking consecutive Event versions after the last" do
    declarations = 10
    event_id = draft!()
    on_exit(fn -> delete_stored(event_id) end)

    {:ok, _published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{event_id: event_id, acting_person_id: @organizer_id},
        DateTime.utc_now()
      )

    person_ids = for _n <- 1..declarations, do: Uniq.UUID.uuid7()
    expected_results = %{interested: declarations}
    expected_event_version = 2 + 2 * declarations
    expected_versions = Enum.to_list(1..expected_event_version)

    results =
      person_ids
      |> Enum.map(fn person_id ->
        Task.async(fn ->
          DeclareInterest.run(EctoEventRepository, EctoParticipationRepository, %{
            event_id: event_id,
            acting_person_id: person_id
          })
        end)
      end)
      |> Task.await_many()

    tally =
      Enum.frequencies_by(results, fn
        {:ok, participation} -> participation.status
        {:error, reason} -> reason
      end)

    event_version =
      Repo.one!(from event in EventRecord, where: event.id == ^event_id, select: event.version)

    by_transaction =
      Repo.all(
        from row in OutboxRow,
          where: fragment("?->>'event_id'", row.payload) == ^event_id,
          order_by: [row.transaction_id, row.sequence],
          select: {row.transaction_id, row.type, row.event_version}
      )

    pairs =
      by_transaction
      |> Enum.filter(fn {_transaction_id, type, _version} ->
        type in ["InterestDeclared", "RosterChanged"]
      end)
      |> Enum.group_by(&elem(&1, 0), fn {_transaction_id, type, version} -> {type, version} end)
      |> Map.values()
      |> Enum.map(fn [{"InterestDeclared", declared}, {"RosterChanged", changed}] ->
        changed - declared
      end)
      |> Enum.uniq()

    versions = by_transaction |> Enum.map(&elem(&1, 2)) |> Enum.sort()

    assert {tally, event_version, versions, pairs} ==
             {expected_results, expected_event_version, expected_versions, [1]}
  end

  # A participant clicking Going twice at once, or the bot and the web app:
  # each confirmation reads the participation Interested, but the stored
  # one changes from Interested once only, so one AttendanceConfirmed and
  # one RosterChanged are recorded, in that order, and every confirmation
  # is answered with the participant Going.
  test "confirmations of attendance of one participant at once store Going once and record one AttendanceConfirmed and one RosterChanged" do
    confirmations = 10
    person_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a97"
    event_id = draft!()
    on_exit(fn -> delete_stored(event_id) end)

    {:ok, _published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{event_id: event_id, acting_person_id: @organizer_id},
        DateTime.utc_now()
      )

    input = %{event_id: event_id, acting_person_id: person_id}

    {:ok, _interested} =
      DeclareInterest.run(EctoEventRepository, EctoParticipationRepository, input)

    expected_results = %{going: confirmations}

    expected_recorded = [
      {"AttendanceConfirmed", %{"event_id" => event_id, "person_id" => person_id}},
      {"RosterChanged", %{"event_id" => event_id}}
    ]

    results =
      1..confirmations
      |> Enum.map(fn _n ->
        Task.async(fn ->
          ConfirmAttendance.run(EctoEventRepository, EctoParticipationRepository, input)
        end)
      end)
      |> Task.await_many()

    tally =
      Enum.frequencies_by(results, fn
        {:ok, participation} -> participation.status
        {:error, reason} -> reason
      end)

    recorded =
      Repo.all(
        from row in OutboxRow,
          where:
            row.type in ["AttendanceConfirmed", "RosterChanged"] and
              fragment("?->>'event_id'", row.payload) == ^event_id,
          order_by: [row.transaction_id, row.sequence],
          select: {row.type, row.payload}
      )
      # The declaration of interest recorded the first RosterChanged.
      |> Enum.drop(1)

    assert {tally, recorded} == {expected_results, expected_recorded}
  end

  # A Going participant clicking Interested twice at once, or the bot and
  # the web app: each declaration reads the participation Going, but the
  # stored one changes from Going once only, so one InterestDeclared and
  # one RosterChanged are recorded, in that order, and every declaration
  # is answered with the participant Interested.
  test "declarations of interest of one Going participant at once store Interested once and record one InterestDeclared and one RosterChanged" do
    declarations = 10
    person_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a96"
    event_id = draft!()
    on_exit(fn -> delete_stored(event_id) end)

    {:ok, _published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{event_id: event_id, acting_person_id: @organizer_id},
        DateTime.utc_now()
      )

    input = %{event_id: event_id, acting_person_id: person_id}

    {:ok, _interested} =
      DeclareInterest.run(EctoEventRepository, EctoParticipationRepository, input)

    {:ok, _going} =
      ConfirmAttendance.run(EctoEventRepository, EctoParticipationRepository, input)

    expected_results = %{interested: declarations}

    expected_recorded = [
      {"InterestDeclared", %{"event_id" => event_id, "person_id" => person_id}},
      {"RosterChanged", %{"event_id" => event_id}}
    ]

    results =
      1..declarations
      |> Enum.map(fn _n ->
        Task.async(fn ->
          DeclareInterest.run(EctoEventRepository, EctoParticipationRepository, input)
        end)
      end)
      |> Task.await_many()

    tally =
      Enum.frequencies_by(results, fn
        {:ok, participation} -> participation.status
        {:error, reason} -> reason
      end)

    recorded =
      Repo.all(
        from row in OutboxRow,
          where:
            row.type in ["InterestDeclared", "RosterChanged"] and
              fragment("?->>'event_id'", row.payload) == ^event_id,
          order_by: [row.transaction_id, row.sequence],
          select: {row.type, row.payload}
      )
      # The first declaration and the confirmation recorded these.
      |> Enum.drop(3)

    assert {tally, recorded} == {expected_results, expected_recorded}
  end

  # A participant clicking Going and Interested in quick turns, or the bot
  # and the web app: every request reads the participation, and a change
  # is stored only from the status it was read in, so the stored changes
  # alternate between Going and Interested, each committing its fact and
  # one RosterChanged, and a request whose change did not land records
  # nothing. The outbox is ordered by transaction ID, which a transaction
  # takes when it locks the event, not when it commits, so the facts are
  # counted rather than read in order: from Interested, the stored status
  # is Going exactly when one more AttendanceConfirmed than
  # InterestDeclared was recorded, which is what the last change
  # committed says.
  test "confirmations and declarations of one participant interleaved record a fact and one RosterChanged per stored change, ending in the status of the last change" do
    sources = 5
    turns = 4
    person_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a95"
    event_id = draft!()
    on_exit(fn -> delete_stored(event_id) end)

    {:ok, _published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{event_id: event_id, acting_person_id: @organizer_id},
        DateTime.utc_now()
      )

    input = %{event_id: event_id, acting_person_id: person_id}

    {:ok, _interested} =
      DeclareInterest.run(EctoEventRepository, EctoParticipationRepository, input)

    expected_results = %{going: sources * turns, interested: sources * turns}

    # Each source (the bot, the web app) sends the participant's clicks on
    # Going then Interested in turns, as they change their mind, so changes
    # keep landing while the sources interleave.
    results =
      1..sources
      |> Enum.map(fn _n ->
        Task.async(fn ->
          for _turn <- 1..turns, use_case <- [ConfirmAttendance, DeclareInterest] do
            use_case.run(EctoEventRepository, EctoParticipationRepository, input)
          end
        end)
      end)
      |> Task.await_many()
      |> List.flatten()

    tally =
      Enum.frequencies_by(results, fn
        {:ok, participation} -> participation.status
        {:error, reason} -> reason
      end)

    transactions =
      Repo.all(
        from row in OutboxRow,
          where:
            row.type in ["InterestDeclared", "AttendanceConfirmed", "RosterChanged"] and
              fragment("?->>'event_id'", row.payload) == ^event_id,
          order_by: [row.transaction_id, row.sequence],
          select: {row.transaction_id, row.type}
      )
      |> Enum.chunk_by(fn {transaction_id, _type} -> transaction_id end)
      |> Enum.map(fn rows -> Enum.map(rows, fn {_transaction_id, type} -> type end) end)
      # The declaration before the race recorded the first.
      |> Enum.drop(1)

    expected_tails = [["RosterChanged"]]
    expected_facts = ["AttendanceConfirmed", "InterestDeclared"]
    # From Interested, alternating changes leave as many Going as
    # Interested changes, or one Going more.
    status_by_lead = %{0 => :interested, 1 => :going}

    tails = transactions |> Enum.map(&tl/1) |> Enum.uniq()
    facts = Enum.frequencies_by(transactions, &hd/1)
    lead = Map.get(facts, "AttendanceConfirmed", 0) - Map.get(facts, "InterestDeclared", 0)

    {:ok, stored} =
      EctoParticipationRepository.fetch(EventId.new!(event_id), PersonId.new!(person_id))

    assert {tally, tails, Map.keys(facts) -- expected_facts, Map.fetch(status_by_lead, lead)} ==
             {expected_results, expected_tails, [], {:ok, stored.status}}
  end

  # A Person with no participation clicking Can't make it twice at once, or
  # the bot and the web app: each decline finds no participation, but the
  # event and the Person have one row at most, so one is stored and one
  # ParticipationDeclined recorded, with no RosterChanged since they never
  # were on the roster, and every decline is answered with the Person
  # Declined.
  test "declines of one Person with no participation at once store one participation and record one ParticipationDeclined and no RosterChanged" do
    declines = 10
    person_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a94"
    event_id = publish_draft!()
    on_exit(fn -> delete_stored(event_id) end)
    input = %{event_id: event_id, acting_person_id: person_id}
    expected_results = %{declined: declines}
    expected_stored = 1

    expected_recorded = [
      {"ParticipationDeclined", %{"event_id" => event_id, "person_id" => person_id}}
    ]

    results =
      1..declines
      |> Enum.map(fn _n ->
        Task.async(fn ->
          DeclineParticipation.run(EctoEventRepository, EctoParticipationRepository, input)
        end)
      end)
      |> Task.await_many()

    stored =
      Repo.aggregate(
        from(participation in ParticipationRecord, where: participation.event_id == ^event_id),
        :count
      )

    assert {tally(results), stored, rsvp_recorded(event_id)} ==
             {expected_results, expected_stored, expected_recorded}
  end

  # An Interested participant clicking Can't make it twice at once: each
  # decline reads the participation Interested, but the stored one changes
  # from Interested once only, so one ParticipationDeclined and one
  # RosterChanged are recorded, in that order, and every decline is
  # answered with the participant Declined.
  test "declines of one Interested participant at once store Declined once and record one ParticipationDeclined and one RosterChanged" do
    declines = 10
    person_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a93"
    event_id = publish_draft!()
    on_exit(fn -> delete_stored(event_id) end)
    input = %{event_id: event_id, acting_person_id: person_id}

    {:ok, _interested} =
      DeclareInterest.run(EctoEventRepository, EctoParticipationRepository, input)

    expected_results = %{declined: declines}

    expected_recorded = [
      {"ParticipationDeclined", %{"event_id" => event_id, "person_id" => person_id}},
      {"RosterChanged", %{"event_id" => event_id}}
    ]

    results =
      1..declines
      |> Enum.map(fn _n ->
        Task.async(fn ->
          DeclineParticipation.run(EctoEventRepository, EctoParticipationRepository, input)
        end)
      end)
      |> Task.await_many()

    # The declaration of interest recorded the first two.
    recorded = event_id |> rsvp_recorded() |> Enum.drop(2)

    assert {tally(results), recorded} == {expected_results, expected_recorded}
  end

  # A participant clicking Going, Interested and Can't make it in quick
  # turns, or the bot and the web app: every request reads the
  # participation, and a change is stored only from the status it was read
  # in, so each stored change commits its fact and one RosterChanged, and a
  # request whose change did not land records nothing. Going read while
  # Declined is refused as not on the roster, recording nothing. The
  # outbox is ordered by transaction ID, which a transaction takes when it
  # locks the event, not when it commits, so the transactions are checked
  # one by one rather than in order, and the stored status against the
  # statuses the facts recorded could leave. A decline is never refused
  # here, the event being Scheduled, so each source's decline is answered
  # Declined: the participation, Interested before the race, was then
  # Declined, which only a stored decline makes it, so at least one
  # ParticipationDeclined lands on every run.
  test "declines racing confirmations and declarations of one participant record a fact and one RosterChanged per stored change, recording nothing for a refused Going" do
    sources = 5
    turns = 4
    person_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a92"
    event_id = publish_draft!()
    on_exit(fn -> delete_stored(event_id) end)
    input = %{event_id: event_id, acting_person_id: person_id}

    {:ok, _interested} =
      DeclareInterest.run(EctoEventRepository, EctoParticipationRepository, input)

    results =
      1..sources
      |> Enum.map(fn _n ->
        Task.async(fn ->
          for _turn <- 1..turns,
              use_case <- [ConfirmAttendance, DeclineParticipation, DeclareInterest] do
            use_case.run(EctoEventRepository, EctoParticipationRepository, input)
          end
        end)
      end)
      |> Task.await_many()
      |> List.flatten()

    transactions =
      Repo.all(
        from row in OutboxRow,
          where:
            row.type in [
              "InterestDeclared",
              "AttendanceConfirmed",
              "ParticipationDeclined",
              "RosterChanged"
            ] and fragment("?->>'event_id'", row.payload) == ^event_id,
          order_by: [row.transaction_id, row.sequence],
          select: {row.transaction_id, row.type}
      )
      |> Enum.chunk_by(fn {transaction_id, _type} -> transaction_id end)
      |> Enum.map(fn rows -> Enum.map(rows, fn {_transaction_id, type} -> type end) end)
      # The declaration before the race recorded the first.
      |> Enum.drop(1)

    expected_outcomes = MapSet.new([:interested, :going, :declined, :not_on_roster])
    expected_tails = [["RosterChanged"]]
    expected_facts = ["AttendanceConfirmed", "InterestDeclared", "ParticipationDeclined"]

    status_by_fact = %{
      "AttendanceConfirmed" => :going,
      "InterestDeclared" => :interested,
      "ParticipationDeclined" => :declined
    }

    outcomes = results |> tally() |> Map.keys() |> MapSet.new()
    tails = transactions |> Enum.map(&tl/1) |> Enum.uniq()
    facts = transactions |> Enum.map(&hd/1) |> Enum.uniq()

    {:ok, stored} =
      EctoParticipationRepository.fetch(EventId.new!(event_id), PersonId.new!(person_id))

    stored_by_a_fact? = stored.status in Enum.map(facts, &Map.fetch!(status_by_fact, &1))

    assert {MapSet.subset?(outcomes, expected_outcomes), :declined in outcomes, tails,
            facts -- expected_facts, "ParticipationDeclined" in facts, stored_by_a_fact?} ==
             {true, true, expected_tails, [], true, true}
  end

  # Two clicks on Withdraw at once, or the bot and the web app: every
  # withdrawal reads the participation Going, but the stored one changes
  # from Going once only, so one ParticipantWithdrew and one RosterChanged
  # are recorded, in that order, the bot tells the organizers once, and
  # every withdrawal is answered with the participant Withdrawn.
  test "withdrawals of one Going participant at once store Withdrawn once and record one ParticipantWithdrew and one RosterChanged" do
    withdrawals = 10
    person_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a91"
    event_id = publish_draft!()
    on_exit(fn -> delete_stored(event_id) end)
    input = %{event_id: event_id, acting_person_id: person_id}

    for use_case <- [DeclareInterest, ConfirmAttendance] do
      {:ok, _participation} =
        use_case.run(EctoEventRepository, EctoParticipationRepository, input)
    end

    expected_results = %{withdrawn: withdrawals}

    expected_recorded = [
      {"ParticipantWithdrew", %{"event_id" => event_id, "person_id" => person_id}},
      {"RosterChanged", %{"event_id" => event_id}}
    ]

    results =
      1..withdrawals
      |> Enum.map(fn _n ->
        Task.async(fn ->
          WithdrawParticipation.run(EctoEventRepository, EctoParticipationRepository, input)
        end)
      end)
      |> Task.await_many()

    # The declaration of interest and the confirmation recorded the first
    # four.
    recorded = event_id |> rsvp_recorded() |> Enum.drop(4)

    assert {tally(results), recorded} == {expected_results, expected_recorded}
  end

  # Two clicks on Yes, cancel it at once, or two organizers, or the bot and
  # the web app: every cancel reads the event before it took place, but the
  # stored event becomes cancelled once only, so one EventCancelled is
  # recorded, and every cancel is answered with the event cancelled.
  test "cancels of one event at once cancel it once and record one EventCancelled" do
    cancels = 10
    event_id = draft!()
    on_exit(fn -> delete_stored(event_id) end)
    input = %{event_id: event_id, acting_person_id: @organizer_id}
    expected_results = %{cancelled: cancels}

    expected_recorded = [
      {"EventCancelled", %{"event_id" => event_id, "person_id" => @organizer_id}}
    ]

    results =
      1..cancels
      |> Enum.map(fn _n ->
        Task.async(fn -> CancelEvent.run(EctoEventRepository, EctoDatePollRepository, input) end)
      end)
      |> Task.await_many()

    tally =
      Enum.frequencies_by(results, fn
        {:ok, event} -> event.status
        {:error, reason} -> reason
      end)

    recorded =
      Repo.all(
        from row in OutboxRow,
          where:
            row.type == "EventCancelled" and fragment("?->>'event_id'", row.payload) == ^event_id,
          select: {row.type, row.payload}
      )

    assert {tally, recorded} == {expected_results, expected_recorded}
  end

  # Two clicks on the Set date form at once, or two organizers, or the bot
  # and the web app: every set reads the event gauging interest, but the
  # stored event becomes scheduled once only, so one succeeds, the others
  # are refused as scheduled already, and one EventScheduled is recorded.
  test "set dates of one event at once schedule it once and record one EventScheduled" do
    sets = 10
    event_id = draft!("call_for_interest")
    on_exit(fn -> delete_stored(event_id) end)

    {:ok, _published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{event_id: event_id, acting_person_id: @organizer_id},
        DateTime.utc_now()
      )

    input = %{
      event_id: event_id,
      acting_person_id: @organizer_id,
      schedule: %{starts_at_local: "2999-07-03T19:30", time_zone: "Etc/UTC", duration_minutes: 90}
    }

    expected_results = %{scheduled: 1, already_scheduled: sets - 1}

    results =
      1..sets
      |> Enum.map(fn _n ->
        Task.async(fn ->
          SetDate.run(EctoEventRepository, EctoDatePollRepository, input, DateTime.utc_now())
        end)
      end)
      |> Task.await_many()

    tally =
      Enum.frequencies_by(results, fn
        {:ok, event} -> event.status
        {:error, reason} -> reason
      end)

    recorded =
      Repo.aggregate(
        from(row in OutboxRow,
          where:
            row.type == "EventScheduled" and fragment("?->>'event_id'", row.payload) == ^event_id
        ),
        :count
      )

    assert {tally, recorded} == {expected_results, 1}
  end

  # Organizers picking different date options at once, or the bot and the
  # web app: every pick reads the event picking a date and its poll open,
  # but the stored event becomes scheduled once only, so one pick closes the
  # poll and schedules the event with its own date option, and the others
  # are refused as scheduled already.
  test "picks of different date options at once schedule the event once, with the option the poll keeps as chosen" do
    picks = 10
    event_id = draft!("call_for_interest")
    on_exit(fn -> delete_stored(event_id) end)
    poll = publish_with_poll!(event_id)
    version_before = stored_version(event_id)
    expected_results = %{scheduled: 1, already_scheduled: picks - 1}

    results =
      poll.options
      |> Stream.cycle()
      |> Enum.take(picks)
      |> Enum.map(fn option ->
        Task.async(fn ->
          PickDate.run(
            EctoEventRepository,
            EctoDatePollRepository,
            %{event_id: event_id, acting_person_id: @organizer_id, option_id: option.id.value},
            DateTime.utc_now()
          )
        end)
      end)
      |> Task.await_many()

    tally =
      Enum.frequencies_by(results, fn
        {:ok, event} -> event.status
        {:error, reason} -> reason
      end)

    {:ok, event} = EctoEventRepository.fetch(EventId.new!(event_id))
    {:ok, stored_poll} = EctoDatePollRepository.current(event.id)
    chosen = Enum.find(poll.options, &(&1.id == stored_poll.chosen_option_id))

    recorded =
      Repo.all(
        from row in OutboxRow,
          where:
            fragment("?->>'event_id'", row.payload) == ^event_id and
              row.event_version > ^version_before,
          order_by: [row.transaction_id, row.sequence],
          select: {row.type, fragment("?->>'option_id'", row.payload)}
      )

    assert {tally, event.schedule.starts_at, recorded} ==
             {expected_results, chosen.starts_at,
              [
                {"DatePollClosed", nil},
                {"DateChosen", chosen.id.value},
                {"EventScheduled", nil}
              ]}
  end

  # Two clicks on the form's Submit at once, or two organizers: every
  # opening reads an event with no poll open, gauging interest or picking a
  # date with its poll closed, but an event has one open poll at most, so
  # one is stored with one DatePollOpened, and the others are refused as
  # the poll is open already.
  for {label, arrange} <- [
        {"gauging interest", :gauging_interest},
        {"whose poll is closed", :poll_closed}
      ] do
    test "openings of a date poll on one event #{label} at once open one poll and record one DatePollOpened" do
      openings = 10
      event_id = draft!("call_for_interest")
      on_exit(fn -> delete_stored(event_id) end)

      arrange_opening!(unquote(arrange), event_id)
      version_before = stored_version(event_id)

      input = %{
        event_id: event_id,
        acting_person_id: @organizer_id,
        poll: %{
          options: [
            %{starts_at_local: "2999-07-03T19:30"},
            %{starts_at_local: "2999-07-04T19:30"}
          ],
          duration_minutes: 90,
          time_zone: "Etc/UTC",
          deadline_at_local: "2999-07-01T19:30",
          bump_every_day: false
        }
      }

      expected_results = %{open: 1, poll_already_open: openings - 1}

      results =
        1..openings
        |> Enum.map(fn _n ->
          Task.async(fn ->
            OpenDatePoll.run(
              EctoEventRepository,
              EctoDatePollRepository,
              input,
              DateTime.utc_now()
            )
          end)
        end)
        |> Task.await_many()

      tally =
        Enum.frequencies_by(results, fn
          {:ok, poll} -> poll.status
          {:error, reason} -> reason
        end)

      stored =
        Repo.aggregate(
          from(poll in DatePollRecord,
            where: poll.event_id == ^event_id and poll.status == :open
          ),
          :count
        )

      recorded =
        Repo.aggregate(
          from(row in OutboxRow,
            where:
              row.type == "DatePollOpened" and row.event_version > ^version_before and
                fragment("?->>'event_id'", row.payload) == ^event_id
          ),
          :count
        )

      assert {tally, stored, recorded} == {expected_results, 1, 1}
    end
  end

  # Organizers rescheduling while participants click Going at once: every reschedule stores, each EventRescheduled
  # replaces the date the one before it left, and names exactly those
  # Going when it committed, whom it turns back to Interested, so the
  # outbox, replayed in order, ends in the stored roster.
  test "reschedules racing each other and confirmations of attendance name exactly those Going, each from the date the last one left" do
    participants = for n <- 1..6, do: "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4b0#{n}"
    dates = ["2999-07-03T19:30", "2999-07-10T19:30", "2999-07-17T19:30"]
    event_id = publish_draft!()
    on_exit(fn -> delete_stored(event_id) end)

    for person_id <- participants do
      {:ok, _interested} =
        DeclareInterest.run(EctoEventRepository, EctoParticipationRepository, %{
          event_id: event_id,
          acting_person_id: person_id
        })
    end

    reschedules =
      for starts_at_local <- dates ++ dates do
        fn ->
          RescheduleEvent.run(
            EctoEventRepository,
            EctoParticipationRepository,
            %{
              event_id: event_id,
              acting_person_id: @organizer_id,
              schedule: %{
                starts_at_local: starts_at_local,
                time_zone: "Etc/UTC",
                duration_minutes: 90
              }
            },
            DateTime.utc_now()
          )
        end
      end

    # Each clicks Going on the post as drawn when they read it, numbered
    # for the date it had then, as the bot draws it.
    confirmations =
      for person_id <- participants do
        fn ->
          {:ok, drawn} = EctoEventRepository.fetch(EventId.new!(event_id))

          ConfirmAttendance.run(EctoEventRepository, EctoParticipationRepository, %{
            event_id: event_id,
            acting_person_id: person_id,
            expected_schedule_event_version: drawn.schedule_event_version
          })
        end
      end

    results =
      (reschedules ++ confirmations)
      |> Enum.shuffle()
      |> Enum.map(&Task.async/1)
      |> Task.await_many()

    recorded =
      Repo.all(
        from row in OutboxRow,
          where:
            row.type in ["AttendanceConfirmed", "EventRescheduled"] and
              fragment("?->>'event_id'", row.payload) == ^event_id,
          # The order the event changed in: a transaction's ID is taken
          # at its first write, which may come before it waits for the
          # row's lock, so it does not follow the order they committed.
          order_by: row.event_version,
          select: {row.type, row.payload}
      )

    # The original date, as stored in UTC: 18:00 in Paris is 16:00 UTC.
    original_start = "2999-06-12T16:00:00Z"

    {replayed_going, _last_start, chain_breaks} =
      Enum.reduce(recorded, {MapSet.new(), original_start, []}, fn
        {"AttendanceConfirmed", %{"person_id" => person_id}}, {going, start, breaks} ->
          {MapSet.put(going, person_id), start, breaks}

        {"EventRescheduled", payload}, {going, start, breaks} ->
          breaks =
            if payload["previous_schedule"]["starts_at"] == start and
                 MapSet.new(payload["going_cleared_person_ids"]) == going,
               do: breaks,
               else: [payload | breaks]

          {MapSet.new(), payload["schedule"]["starts_at"], breaks}
      end)

    stored_going =
      for participation <- EctoParticipationRepository.roster(EventId.new!(event_id)),
          participation.status == :going,
          into: MapSet.new(),
          do: participation.person_id.value

    # A Going drawn for a date a reschedule moved since is refused,
    # recording nothing: the member never saw the new date.
    failures = for {:error, reason} <- results, reason != :date_changed, do: reason

    assert {failures, chain_breaks, replayed_going} == {[], [], stored_going}
  end

  # Two servers side by side, as a rolling deploy runs the old and the
  # new one together: every run reads the event scheduled and ended, but
  # the stored event becomes took place once only, so one run marks it,
  # the others skip it, none failing, and one EventTookPlace is recorded.
  # Only this event is asserted on: the runs also mark any scheduled event
  # a test killed before its cleanup left in the database.
  test "runs of the marking at once mark an ended event once and record one EventTookPlace" do
    runs = 10
    event_id = draft!()
    on_exit(fn -> delete_stored(event_id) end)
    # The draft starts at 18:00 in Paris, 16:00 UTC, for 60 minutes.
    after_its_end = ~U[2999-06-12 17:00:01Z]
    batch_size = 100
    expected_recorded = [{"EventTookPlace", %{"event_id" => event_id}}]

    {:ok, _published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{event_id: event_id, acting_person_id: @organizer_id},
        DateTime.utc_now()
      )

    outcomes =
      1..runs
      |> Enum.map(fn _n ->
        Task.async(fn ->
          MarkEventsTookPlace.run(EctoEventRepository, after_its_end, batch_size)
        end)
      end)
      |> Task.await_many()

    failed = for outcome <- outcomes, failure <- outcome.failed, do: failure.event_id

    recorded =
      Repo.all(
        from row in OutboxRow,
          where:
            row.type == "EventTookPlace" and fragment("?->>'event_id'", row.payload) == ^event_id,
          select: {row.type, row.payload}
      )

    {:ok, stored} = EctoEventRepository.fetch(EventId.new!(event_id))

    assert {stored.status, failed, recorded} == {:took_place, [], expected_recorded}
  end

  # Two servers side by side, as a rolling deploy runs the old and the
  # new one together, each running the archiving job: every run reads the
  # event due, but the stored event becomes Done once only, under the
  # row's lock, so one run archives it, the others skip it, none failing,
  # and one EventArchived is recorded, raising the Event version once.
  # Only this event is asserted on: the runs also archive any event a test
  # killed before its cleanup left in the database.
  test "runs of the archiving at once archive an event once and record one EventArchived" do
    runs = 10
    event_id = draft!()
    on_exit(fn -> delete_stored(event_id) end)
    # The draft starts at 18:00 in Paris, 16:00 UTC, for 60 minutes.
    took_place_at = ~U[2999-06-12 17:00:01Z]
    archiving_delay = :timer.hours(48)
    due = ~U[2999-06-14 17:00:02Z]
    batch_size = 100
    expected_recorded = [{"EventArchived", %{"event_id" => event_id}}]

    {:ok, _published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{event_id: event_id, acting_person_id: @organizer_id},
        DateTime.utc_now()
      )

    %{marked: _marked} = MarkEventsTookPlace.run(EctoEventRepository, took_place_at, batch_size)
    version_before = stored_version(event_id)

    outcomes =
      1..runs
      |> Enum.map(fn _n ->
        Task.async(fn ->
          ArchiveDueEvents.run(EctoEventRepository, due, archiving_delay, batch_size)
        end)
      end)
      |> Task.await_many()

    failed = for outcome <- outcomes, failure <- outcome.failed, do: failure.event_id

    recorded =
      Repo.all(
        from row in OutboxRow,
          where:
            row.type == "EventArchived" and fragment("?->>'event_id'", row.payload) == ^event_id,
          select: {row.type, row.payload}
      )

    {:ok, stored} = EctoEventRepository.fetch(EventId.new!(event_id))

    assert {stored.status, failed, recorded, stored_version(event_id)} ==
             {:done, [], expected_recorded, version_before + 1}
  end

  # Two servers side by side, each running the poll deadline job: every
  # run reads the poll open and due, but the stored poll closes once only,
  # under its event's row lock, so one run closes it, the others skip it,
  # none failing, and one DatePollClosed is recorded, raising the Event
  # version once. Only this event is asserted on: the runs also close any
  # poll a test killed before its cleanup left in the database.
  test "runs of the poll deadline job at once close a poll once and record one DatePollClosed" do
    runs = 10
    event_id = draft!("call_for_interest")
    on_exit(fn -> delete_stored(event_id) end)
    after_the_deadline = ~U[2999-07-01 19:30:01Z]
    batch_size = 100

    poll = publish_with_poll!(event_id)
    version_before = stored_version(event_id)

    expected_recorded = [
      %{"event_id" => event_id, "date_poll_id" => poll.id.value, "reason" => "deadline"}
    ]

    outcomes =
      1..runs
      |> Enum.map(fn _n ->
        Task.async(fn ->
          CloseDatePollsAtDeadline.run(
            EctoEventRepository,
            EctoDatePollRepository,
            EctoParticipationRepository,
            after_the_deadline,
            batch_size
          )
        end)
      end)
      |> Task.await_many()

    failed = for outcome <- outcomes, failure <- outcome.failed, do: failure.event_id

    recorded =
      Repo.all(
        from row in OutboxRow,
          where:
            row.type == "DatePollClosed" and fragment("?->>'event_id'", row.payload) == ^event_id,
          select: row.payload
      )

    {:ok, stored} = EctoDatePollRepository.current(EventId.new!(event_id))

    assert {stored.status, failed, recorded, stored_version(event_id)} ==
             {:closed, [], expected_recorded, version_before + 1}
  end

  # Two servers side by side, each running the poll bump job: every run
  # reads the poll due for a bump, but the stored poll is bumped once only
  # for a bump instant, under its event's row lock, so one run bumps it,
  # the others skip it, none failing, and one DatePollBumpDue is recorded,
  # raising the Event version once.
  test "runs of the poll bump job at once bump a poll once and record one DatePollBumpDue" do
    runs = 10
    event_id = draft!("call_for_interest")
    on_exit(fn -> delete_stored(event_id) end)
    day_before_the_deadline = ~U[2999-06-30 19:30:00Z]
    batch_size = 100

    poll = publish_with_poll!(event_id)
    version_before = stored_version(event_id)
    expected_recorded = [%{"event_id" => event_id, "date_poll_id" => poll.id.value}]

    failed =
      1..runs
      |> Enum.map(fn _n ->
        Task.async(fn ->
          BumpDatePolls.run(EctoDatePollRepository, day_before_the_deadline, batch_size).failed
        end)
      end)
      |> Task.await_many()
      |> List.flatten()

    recorded =
      Repo.all(
        from row in OutboxRow,
          where:
            row.type == "DatePollBumpDue" and fragment("?->>'event_id'", row.payload) == ^event_id,
          select: row.payload
      )

    {:ok, stored} = EctoDatePollRepository.current(EventId.new!(event_id))

    assert {stored.last_bump_at, failed, recorded, stored_version(event_id)} ==
             {day_before_the_deadline, [], expected_recorded, version_before + 1}
  end

  # Organizers clicking Close poll while the deadline job runs: whichever
  # takes the event row's lock first closes the poll, every click is
  # answered the poll closed, and one DatePollClosed is recorded, its
  # reason the one stored.
  test "early closes and runs of the poll deadline job at once close a poll once and record one DatePollClosed" do
    closes = 5
    runs = 5
    after_the_deadline = ~U[2999-07-01 19:30:01Z]
    event_id = draft!("call_for_interest")
    on_exit(fn -> delete_stored(event_id) end)
    poll = publish_with_poll!(event_id)
    version_before = stored_version(event_id)
    input = %{event_id: event_id, date_poll_id: poll.id.value, acting_person_id: @organizer_id}

    clicks =
      for _click <- 1..closes do
        Task.async(fn ->
          {:ok, view} =
            CloseDatePoll.run(
              EctoEventRepository,
              EctoDatePollRepository,
              EctoParticipationRepository,
              input
            )

          view.poll.status
        end)
      end

    jobs =
      for _run <- 1..runs do
        Task.async(fn ->
          CloseDatePollsAtDeadline.run(
            EctoEventRepository,
            EctoDatePollRepository,
            EctoParticipationRepository,
            after_the_deadline,
            100
          ).failed
        end)
      end

    answered = Task.await_many(clicks)
    failed = jobs |> Task.await_many() |> List.flatten()

    recorded =
      Repo.all(
        from row in OutboxRow,
          where:
            row.type == "DatePollClosed" and fragment("?->>'event_id'", row.payload) == ^event_id,
          select: fragment("?->>'reason'", row.payload)
      )

    {:ok, stored} = EctoDatePollRepository.current(EventId.new!(event_id))

    assert {Enum.uniq(answered), failed, recorded, stored_version(event_id)} ==
             {[:closed], [], [Atom.to_string(stored.closed_reason)], version_before + 1}
  end

  # An organizer picking or setting the date, or cancelling, in the
  # instant the deadline job closes the poll: whichever takes the event
  # row's lock first closes it, the command goes through either way, and
  # the poll has one DatePollClosed, recorded before what the command
  # records, each with the next Event version.
  for {command, recorded_types} <- [
        pick_date: ["DateChosen", "EventScheduled"],
        set_date: ["EventScheduled"],
        cancel: ["EventCancelled"]
      ] do
    test "a #{command} and runs of the poll deadline job at once close a poll once and record one DatePollClosed, then #{Enum.join(recorded_types, " and ")}" do
      runs = 5
      batch_size = 100
      after_the_deadline = ~U[2999-07-01 19:30:01Z]
      event_id = draft!("call_for_interest")
      on_exit(fn -> delete_stored(event_id) end)
      poll = publish_with_poll!(event_id)
      version_before = stored_version(event_id)

      jobs =
        for _run <- 1..runs do
          Task.async(fn ->
            CloseDatePollsAtDeadline.run(
              EctoEventRepository,
              EctoDatePollRepository,
              EctoParticipationRepository,
              after_the_deadline,
              batch_size
            ).failed
          end)
        end

      commanded = Task.async(fn -> elem(move_on(unquote(command), event_id, poll), 0) end)
      failed = jobs |> Task.await_many() |> List.flatten()
      answered = Task.await(commanded)

      recorded =
        Repo.all(
          from row in OutboxRow,
            where:
              fragment("?->>'event_id'", row.payload) == ^event_id and
                row.event_version > ^version_before,
            order_by: [row.transaction_id, row.sequence],
            select: {row.type, row.event_version, fragment("?->>'reason'", row.payload)}
        )

      {:ok, stored} = EctoDatePollRepository.current(EventId.new!(event_id))

      recorded_types = unquote(recorded_types)

      expected_recorded = [
        {"DatePollClosed", version_before + 1, Atom.to_string(stored.closed_reason)}
        | for(
            {type, n} <- Enum.with_index(recorded_types, 2),
            do: {type, version_before + n, nil}
          )
      ]

      assert {answered, failed, stored.status, recorded, stored_version(event_id)} ==
               {:ok, [], :closed, expected_recorded, version_before + length(expected_recorded)}
    end
  end

  # Voters answering in the instant two servers' deadline jobs close a poll
  # with auto-accept on: whatever the order, one run closes it and chooses,
  # in one transaction, what leads the tally that close froze, or nothing
  # on a tie. A vote is either in that tally or refused.
  test "votes and runs of the poll deadline job at once choose the clear leader of the tally the close freezes, once" do
    runs = 4
    batch_size = 100
    after_the_deadline = ~U[2999-07-01 19:30:01Z]
    first_voter = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a90"
    late_voters = for n <- 1..3, do: "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a9#{n}"
    event_id = draft!("call_for_interest")
    on_exit(fn -> delete_stored(event_id) end)
    poll = publish_with_poll!(event_id, true)

    for person_id <- [first_voter | late_voters] do
      {:ok, _participation} =
        DeclareInterest.run(EctoEventRepository, EctoParticipationRepository, %{
          event_id: event_id,
          acting_person_id: person_id
        })
    end

    {:ok, _view} = vote(event_id, first_voter, poll, [:yes, :no])
    version_before = stored_version(event_id)

    votes =
      for person_id <- late_voters,
          do: Task.async(fn -> vote(event_id, person_id, poll, [:no, :yes]) end)

    jobs =
      for _run <- 1..runs do
        Task.async(fn ->
          CloseDatePollsAtDeadline.run(
            EctoEventRepository,
            EctoDatePollRepository,
            EctoParticipationRepository,
            after_the_deadline,
            batch_size
          ).failed
        end)
      end

    answered = Task.await_many(votes)
    failed = jobs |> Task.await_many() |> List.flatten()

    closing =
      Repo.all(
        from row in OutboxRow,
          where:
            fragment("?->>'event_id'", row.payload) == ^event_id and
              row.event_version > ^version_before and
              row.type in ["DatePollClosed", "DateChosen", "EventScheduled"],
          order_by: [row.transaction_id, row.sequence],
          select: {row.transaction_id, row.type}
      )

    {:ok, view} =
      GetDatePoll.run(
        EctoEventRepository,
        EctoDatePollRepository,
        EctoParticipationRepository,
        %{event_id: event_id, acting_person_id: nil}
      )

    {expected_chosen, expected_types} = decided_by(view.tally.leader)

    taken = Enum.count(answered, &match?({:ok, _view}, &1))
    refused = Enum.count(answered, &(&1 == {:error, :poll_closed}))

    assert {failed, taken + refused, length(view.counted)} == {[], length(late_voters), taken + 1}

    assert {view.poll.chosen_option_id, Enum.map(closing, &elem(&1, 1)),
            closing |> Enum.uniq_by(&elem(&1, 0)) |> length()} ==
             {expected_chosen, expected_types, 1}
  end

  # What the close of a poll with auto-accept on chooses, and records, when
  # its tally ends with that leader.
  defp decided_by({:clear_leader, option_id}),
    do: {option_id, ["DatePollClosed", "DateChosen", "EventScheduled"]}

  defp decided_by({:tie, _option_ids}), do: {nil, ["DatePollClosed"]}

  # The ballot's answers in the order of the poll's date options.
  defp vote(event_id, person_id, poll, answers) do
    VoteOnDatePoll.run(
      EctoEventRepository,
      EctoDatePollRepository,
      EctoParticipationRepository,
      %{
        event_id: event_id,
        acting_person_id: person_id,
        answers: Enum.zip_with(poll.options, answers, &%{option_id: &1.id.value, answer: &2})
      }
    )
  end

  defp move_on(:pick_date, event_id, poll) do
    [option | _others] = poll.options

    PickDate.run(
      EctoEventRepository,
      EctoDatePollRepository,
      %{event_id: event_id, acting_person_id: @organizer_id, option_id: option.id.value},
      DateTime.utc_now()
    )
  end

  defp move_on(:cancel, event_id, _poll),
    do:
      CancelEvent.run(EctoEventRepository, EctoDatePollRepository, %{
        event_id: event_id,
        acting_person_id: @organizer_id
      })

  defp move_on(:set_date, event_id, _poll) do
    input = %{
      event_id: event_id,
      acting_person_id: @organizer_id,
      schedule: %{starts_at_local: "2999-07-10T19:30", time_zone: "Etc/UTC", duration_minutes: 90}
    }

    SetDate.run(EctoEventRepository, EctoDatePollRepository, input, DateTime.utc_now())
  end

  # The call for interest `event_id` published, gauging interest, or with a
  # poll an organizer opened on it then closed.
  defp arrange_opening!(:gauging_interest, event_id) do
    {:ok, _published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{event_id: event_id, acting_person_id: @organizer_id},
        DateTime.utc_now()
      )
  end

  defp arrange_opening!(:poll_closed, event_id) do
    poll = publish_with_poll!(event_id)

    {:ok, _closed} =
      CloseDatePoll.run(
        EctoEventRepository,
        EctoDatePollRepository,
        EctoParticipationRepository,
        %{
          event_id: event_id,
          date_poll_id: poll.id.value,
          acting_person_id: @organizer_id
        }
      )
  end

  # The call for interest `event_id` published, then a poll opened on it,
  # whose deadline is 2999-07-01 at 19:30 UTC.
  defp publish_with_poll!(event_id, auto_accept \\ false) do
    {:ok, _published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{event_id: event_id, acting_person_id: @organizer_id},
        DateTime.utc_now()
      )

    {:ok, poll} =
      OpenDatePoll.run(
        EctoEventRepository,
        EctoDatePollRepository,
        %{
          event_id: event_id,
          acting_person_id: @organizer_id,
          poll: %{
            options: [
              %{starts_at_local: "2999-07-03T19:30"},
              %{starts_at_local: "2999-07-04T19:30"}
            ],
            duration_minutes: 90,
            time_zone: "Etc/UTC",
            deadline_at_local: "2999-07-01T19:30",
            bump_every_day: false,
            auto_accept: auto_accept
          }
        },
        DateTime.utc_now()
      )

    poll
  end

  defp stored_version(event_id),
    do: Repo.one!(from event in EventRecord, where: event.id == ^event_id, select: event.version)

  # A draft by the organizer, published: Scheduled.
  defp publish_draft! do
    event_id = draft!()

    {:ok, _published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{event_id: event_id, acting_person_id: @organizer_id},
        DateTime.utc_now()
      )

    event_id
  end

  defp tally(results) do
    Enum.frequencies_by(results, fn
      {:ok, participation} -> participation.status
      {:error, reason} -> reason
    end)
  end

  # The domain events the event's RSVP answers and withdrawals recorded,
  # oldest first.
  defp rsvp_recorded(event_id) do
    Repo.all(
      from row in OutboxRow,
        where:
          row.type in [
            "InterestDeclared",
            "AttendanceConfirmed",
            "ParticipationDeclined",
            "ParticipantWithdrew",
            "RosterChanged"
          ] and fragment("?->>'event_id'", row.payload) == ^event_id,
        order_by: [row.transaction_id, row.sequence],
        select: {row.type, row.payload}
    )
  end

  defp draft!(mode \\ "fixed_date") do
    {:ok, event, :drafted} =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{
          acting_person_id: @organizer_id,
          idempotency_key: "concurrent-publishes:#{System.unique_integer([:positive])}",
          discord_server_id: "1100000000000000099",
          title: "Picnic by the lake",
          description: "",
          mode: mode,
          schedule: %{
            starts_at_local: "2999-06-12T18:00",
            time_zone: "Europe/Paris",
            duration_minutes: 60
          }
        },
        DateTime.utc_now()
      )

    event.id.value
  end

  defp delete_stored(event_id) do
    Repo.delete_all(
      from row in OutboxRow, where: fragment("?->>'event_id'", row.payload) == ^event_id
    )

    Repo.delete_all(
      from participation in ParticipationRecord, where: participation.event_id == ^event_id
    )

    polls = from poll in DatePollRecord, where: poll.event_id == ^event_id

    for record <- [BallotAnswerRecord, BallotRecord] do
      Repo.delete_all(
        from row in record,
          where: row.date_poll_id in subquery(select(polls, [poll], poll.id))
      )
    end

    Repo.delete_all(
      from option in DateOptionRecord,
        where: option.date_poll_id in subquery(select(polls, [poll], poll.id))
    )

    Repo.delete_all(polls)
    Repo.delete_all(from request in DraftRequestRecord, where: request.event_id == ^event_id)
    Repo.delete_all(from event in EventRecord, where: event.id == ^event_id)
  end
end
