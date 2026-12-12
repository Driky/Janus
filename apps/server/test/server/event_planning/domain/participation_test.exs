defmodule Server.EventPlanning.Domain.ParticipationTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Server.EventPlanning.Domain.AttendanceConfirmed
  alias Server.EventPlanning.Domain.ChannelId
  alias Server.EventPlanning.Domain.Description
  alias Server.EventPlanning.Domain.DiscordServerId
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.ForumPostReference
  alias Server.EventPlanning.Domain.InterestDeclared
  alias Server.EventPlanning.Domain.ParticipantWithdrew
  alias Server.EventPlanning.Domain.Participation
  alias Server.EventPlanning.Domain.ParticipationDeclined
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.RosterChanged
  alias Server.EventPlanning.Domain.Title

  @event_id EventId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c")
  @organizer PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b")
  @person PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d")

  for status <- [:gauging_interest, :picking_a_date, :scheduled] do
    # The fact first, then the roster change it caused, so a consumer of
    # the outbox reads them in that order.
    test "makes a Person Interested in an event that is #{status}, recording InterestDeclared, then RosterChanged" do
      event = event(unquote(status))

      expected_participation = %Participation{
        event_id: @event_id,
        person_id: @person,
        status: :interested
      }

      expected_recorded = [
        %InterestDeclared{event_id: @event_id, person_id: @person},
        %RosterChanged{event_id: @event_id}
      ]

      result = Participation.declare_interest(event, @person, nil)

      assert result == {:ok, expected_participation, expected_recorded}
    end
  end

  # Interested is an RSVP answer too: a Going participant who clicks it is
  # Interested again, a change of their status on the roster.
  test "makes a Going participant Interested again, recording InterestDeclared, then RosterChanged" do
    event = event(:scheduled)
    going = participation(:going)
    expected_participation = participation(:interested)

    expected_recorded = [
      %InterestDeclared{event_id: @event_id, person_id: @person},
      %RosterChanged{event_id: @event_id}
    ]

    result = Participation.declare_interest(event, @person, going)

    assert result == {:ok, expected_participation, expected_recorded}
  end

  # A draft is seen by its organizers only, and has no post to click on:
  # only the API lets an organizer ask.
  test "refuses interest in a draft as not published" do
    draft = event(:draft)

    result = Participation.declare_interest(draft, @organizer, nil)

    assert result == {:error, :not_published}
  end

  # No story reaches these statuses yet: the rule is held for when one does.
  for status <- [:took_place, :settling_up, :done, :cancelled] do
    test "refuses interest in an event that is #{status} as no longer open" do
      event = event(unquote(status))

      result = Participation.declare_interest(event, @person, nil)

      assert result == {:error, :no_longer_open}
    end
  end

  # A repeat click, or the bot and the web app both: however often a
  # Person declares interest, they are on the roster once, and the
  # consumers hear of it once. What the first declaration records is
  # pinned by the test above.
  property "records what the first declaration records once, however many times a Person declares interest" do
    event = event(:scheduled)

    {:ok, expected_participation, expected_recorded} =
      Participation.declare_interest(event, @person, nil)

    check all declarations <- integer(1..20) do
      {participation, recorded} =
        Enum.reduce(1..declarations, {nil, []}, fn _declaration, {participation, recorded} ->
          {:ok, participation, new} =
            Participation.declare_interest(event, @person, participation)

          {participation, recorded ++ new}
        end)

      assert {participation, recorded} == {expected_participation, expected_recorded}
    end
  end

  # The fact first, then the roster change it caused, as for interest: a
  # status change between Interested and Going is a change to the roster.
  test "makes an Interested participant Going in a scheduled event, recording AttendanceConfirmed, then RosterChanged" do
    event = event(:scheduled)
    interested = participation(:interested)
    expected_participation = participation(:going)

    expected_recorded = [
      %AttendanceConfirmed{event_id: @event_id, person_id: @person},
      %RosterChanged{event_id: @event_id}
    ]

    result = Participation.confirm_attendance(event, @person, interested)

    assert result == {:ok, expected_participation, expected_recorded}
  end

  # A reschedule turns everyone Going back to Interested, so a participant
  # Going now confirmed the current date: their click on a Going drawn
  # before the reschedule is a harmless repeat, not a confirmation of a
  # date they never saw.
  test "leaves a Going participant Going from a Going drawn for an older date, recording nothing" do
    published_version = 2
    rescheduled_version = 5
    event = %{event(:scheduled) | schedule_event_version: rescheduled_version}
    going = participation(:going)

    result =
      Participation.confirm_attendance(event, @person, going,
        seen_schedule_event_version: published_version
      )

    assert result == {:ok, going, []}
  end

  # Going is offered once the date is fixed for good: a call for interest's
  # tentative date, or a date poll's options, may still move.
  for status <- [:gauging_interest, :picking_a_date] do
    test "refuses Going in an event that is #{status} as not scheduled" do
      event = event(unquote(status))
      interested = participation(:interested)

      result = Participation.confirm_attendance(event, @person, interested)

      assert result == {:error, :not_scheduled}
    end
  end

  # A draft is seen by its organizers only, and has no post to click on:
  # only the API lets an organizer ask.
  test "refuses Going in a draft as not published" do
    draft = event(:draft)
    interested = participation(:interested)

    result = Participation.confirm_attendance(draft, @person, interested)

    assert result == {:error, :not_published}
  end

  # The scheduler marks a scheduled event Took place, and an organizer
  # cancels one: a click on a card drawn before lands after.
  for status <- [:took_place, :settling_up, :done, :cancelled] do
    test "refuses Going in an event that is #{status} as no longer open" do
      event = event(unquote(status))
      interested = participation(:interested)

      result = Participation.confirm_attendance(event, @person, interested)

      assert result == {:error, :no_longer_open}
    end
  end

  # The actor of Going is a participant on the roster: anyone joins as
  # Interested first, then confirms.
  test "refuses Going to a Person with no participation in the event as not on the roster" do
    event = event(:scheduled)

    result = Participation.confirm_attendance(event, @person, nil)

    assert result == {:error, :not_on_roster}
  end

  # The event's refusals come before the participation's, so a Person who
  # never clicked Interested learns first that Going is not open yet.
  test "refuses Going to a Person not on the roster of an event gauging interest as not scheduled" do
    event = event(:gauging_interest)

    result = Participation.confirm_attendance(event, @person, nil)

    assert result == {:error, :not_scheduled}
  end

  # A repeat click, or the bot and the web app both: however often a
  # participant confirms, they are Going once, and the consumers hear of it
  # once. What the first confirmation records is pinned above.
  property "records what the first confirmation records once, however many times a participant confirms Going" do
    event = event(:scheduled)
    interested = participation(:interested)

    {:ok, expected_participation, expected_recorded} =
      Participation.confirm_attendance(event, @person, interested)

    check all confirmations <- integer(1..20) do
      {participation, recorded} =
        Enum.reduce(1..confirmations, {interested, []}, fn _confirmation,
                                                           {participation, recorded} ->
          {:ok, participation, new} =
            Participation.confirm_attendance(event, @person, participation)

          {participation, recorded ++ new}
        end)

      assert {participation, recorded} == {expected_participation, expected_recorded}
    end
  end

  # Interested, Going and Can't make it are a Person's RSVP answers, and
  # Withdraw takes them off the roster, clicked in any order: whatever the
  # sequence, the participant stands where the last answer put them, and an
  # answer records its fact exactly when it changes their status, followed
  # by RosterChanged exactly when it changes the roster, so the consumers
  # of the outbox follow the roster change by change. Going or Withdraw off
  # the roster, before any Interested, after a decline or after a
  # withdrawal, and Can't make it after a withdrawal, are refused, changing
  # nothing.
  property "leaves a participant where their last answer put them, recording its fact for each change, then RosterChanged for each change to the roster" do
    event = event(:scheduled)

    check all answers <-
                list_of(member_of([:interested, :going, :declined, :withdrawn]), max_length: 20) do
      {participation, recorded} =
        Enum.reduce(answers, {nil, []}, fn answer, {participation, recorded} ->
          case answer(answer, event, participation) do
            {:ok, answered, new} ->
              {answered, recorded ++ new}

            {:error, reason} when reason in [:not_on_roster, :withdrawn] ->
              {participation, recorded}
          end
        end)

      {expected_status, expected_recorded} = model(answers)

      assert {participation && participation.status, recorded} ==
               {expected_status, expected_recorded}
    end
  end

  # A Person who never clicked Interested can say they are not coming:
  # they become a participant, Declined, but they never were on the
  # roster, so the roster does not change.
  test "makes a Person with no participation Declined, recording ParticipationDeclined only" do
    event = event(:scheduled)
    expected_participation = participation(:declined)
    expected_recorded = [%ParticipationDeclined{event_id: @event_id, person_id: @person}]

    result = Participation.decline_participation(event, @person, nil)

    assert result == {:ok, expected_participation, expected_recorded}
  end

  # The fact first, then the roster change it caused: a participant on the
  # roster who says they are not coming leaves it.
  for status <- [:interested, :going] do
    test "makes a participant #{status} Declined, recording ParticipationDeclined, then RosterChanged" do
      event = event(:scheduled)
      on_roster = participation(unquote(status))
      expected_participation = participation(:declined)

      expected_recorded = [
        %ParticipationDeclined{event_id: @event_id, person_id: @person},
        %RosterChanged{event_id: @event_id}
      ]

      result = Participation.decline_participation(event, @person, on_roster)

      assert result == {:ok, expected_participation, expected_recorded}
    end
  end

  # A draft is seen by its organizers only, and has no post to click on:
  # only the API lets an organizer ask.
  test "refuses a decline in a draft as not published" do
    draft = event(:draft)

    result = Participation.decline_participation(draft, @organizer, nil)

    assert result == {:error, :not_published}
  end

  # The scheduler marks a scheduled event Took place, and an organizer
  # cancels one: a click on a card drawn before lands after.
  for status <- [:took_place, :settling_up, :done, :cancelled] do
    test "refuses a decline in an event that is #{status} as no longer open" do
      event = event(unquote(status))
      interested = participation(:interested)

      result = Participation.decline_participation(event, @person, interested)

      assert result == {:error, :no_longer_open}
    end
  end

  # A repeat click, or the bot and the web app both: however often a Person
  # declines, they are Declined once, and the consumers hear of it once.
  # What the first decline records is pinned above.
  property "records what the first decline records once, however many times a Person declines" do
    event = event(:scheduled)

    {:ok, expected_participation, expected_recorded} =
      Participation.decline_participation(event, @person, nil)

    check all declines <- integer(1..20) do
      {participation, recorded} =
        Enum.reduce(1..declines, {nil, []}, fn _decline, {participation, recorded} ->
          {:ok, participation, new} =
            Participation.decline_participation(event, @person, participation)

          {participation, recorded ++ new}
        end)

      assert {participation, recorded} == {expected_participation, expected_recorded}
    end
  end

  # A Declined participant is off the roster whatever the date: their
  # click on a Can't make it drawn before a reschedule is a harmless
  # repeat, not an answer for a date they never saw.
  test "leaves a Declined participant Declined from a Can't make it drawn for an older date, recording nothing" do
    published_version = 2
    rescheduled_version = 5
    event = %{event(:scheduled) | schedule_event_version: rescheduled_version}
    declined = participation(:declined)

    result =
      Participation.decline_participation(event, @person, declined,
        seen_schedule_event_version: published_version
      )

    assert result == {:ok, declined, []}
  end

  # A participant who declined comes back the way anyone joins: Interested,
  # which puts them back on the roster.
  test "makes a Declined participant Interested again, recording InterestDeclared, then RosterChanged" do
    event = event(:scheduled)
    declined = participation(:declined)
    expected_participation = participation(:interested)

    expected_recorded = [
      %InterestDeclared{event_id: @event_id, person_id: @person},
      %RosterChanged{event_id: @event_id}
    ]

    result = Participation.declare_interest(event, @person, declined)

    assert result == {:ok, expected_participation, expected_recorded}
  end

  # A participant who declined is off the roster: they come back
  # Interested first, then confirm Going, as anyone joins.
  test "refuses Going to a Declined participant as not on the roster" do
    event = event(:scheduled)
    declined = participation(:declined)

    result = Participation.confirm_attendance(event, @person, declined)

    assert result == {:error, :not_on_roster}
  end

  # The fact first, then the roster change it caused: a participant on the
  # roster who withdraws leaves it, and stays a participant, Withdrawn.
  for status <- [:interested, :going] do
    test "makes a participant #{status} Withdrawn, recording ParticipantWithdrew, then RosterChanged" do
      event = event(:scheduled)
      on_roster = participation(unquote(status))
      expected_participation = participation(:withdrawn)

      expected_recorded = [
        %ParticipantWithdrew{event_id: @event_id, person_id: @person},
        %RosterChanged{event_id: @event_id}
      ]

      result = Participation.withdraw_participation(event, @person, on_roster)

      assert result == {:ok, expected_participation, expected_recorded}
    end
  end

  # A repeat click, or the bot and the web app both: a participant already
  # Withdrawn stays so, and the consumers hear of it once.
  test "leaves a Withdrawn participant Withdrawn, recording nothing" do
    event = event(:scheduled)
    withdrawn = participation(:withdrawn)

    result = Participation.withdraw_participation(event, @person, withdrawn)

    assert result == {:ok, withdrawn, []}
  end

  # Withdrawing is leaving the roster: a Person who never joined it has
  # nothing to withdraw from.
  test "refuses a withdrawal to a Person with no participation as not on the roster" do
    event = event(:scheduled)

    result = Participation.withdraw_participation(event, @person, nil)

    assert result == {:error, :not_on_roster}
  end

  # A participant who declined already left the roster: withdrawing would
  # turn Can't make it into a withdrawal, which keeps expense shares.
  test "refuses a withdrawal to a Declined participant as not on the roster" do
    event = event(:scheduled)
    declined = participation(:declined)

    result = Participation.withdraw_participation(event, @person, declined)

    assert result == {:error, :not_on_roster}
  end

  # A draft is seen by its organizers only, and has no roster yet: only
  # the API lets an organizer ask.
  test "refuses a withdrawal from a draft as not published" do
    draft = event(:draft)

    result = Participation.withdraw_participation(draft, @organizer, nil)

    assert result == {:error, :not_published}
  end

  # The scheduler marks a scheduled event Took place, and an organizer
  # cancels one: a click on a tab drawn before lands after.
  for status <- [:took_place, :settling_up, :done, :cancelled] do
    test "refuses a withdrawal from an event that is #{status} as no longer open" do
      event = event(unquote(status))
      going = participation(:going)

      result = Participation.withdraw_participation(event, @person, going)

      assert result == {:error, :no_longer_open}
    end
  end

  # A participant who withdrew comes back on their own the way anyone
  # joins, Interested first, while the event accepts new attendees: every
  # event does until the story that adds that setting.
  test "makes a Withdrawn participant Interested again, recording InterestDeclared, then RosterChanged" do
    event = event(:scheduled)
    withdrawn = participation(:withdrawn)
    expected_participation = participation(:interested)

    expected_recorded = [
      %InterestDeclared{event_id: @event_id, person_id: @person},
      %RosterChanged{event_id: @event_id}
    ]

    result = Participation.declare_interest(event, @person, withdrawn)

    assert result == {:ok, expected_participation, expected_recorded}
  end

  # A participant who withdrew is off the roster: they come back
  # Interested first, then confirm Going, as anyone joins.
  test "refuses Going to a Withdrawn participant as not on the roster" do
    event = event(:scheduled)
    withdrawn = participation(:withdrawn)

    result = Participation.confirm_attendance(event, @person, withdrawn)

    assert result == {:error, :not_on_roster}
  end

  # Turning Withdrawn into Declined would let one who withdrew skip the
  # rule that they come back only while the event accepts new attendees (a
  # Declined Person may click Interested at any time), and would lose that
  # they withdrew, which keeps their expense shares.
  test "refuses a decline to a Withdrawn participant as withdrawn" do
    event = event(:scheduled)
    withdrawn = participation(:withdrawn)

    result = Participation.decline_participation(event, @person, withdrawn)

    assert result == {:error, :withdrawn}
  end

  # A reschedule clears a confirmation for the old date: it turns the
  # participant Going back to Interested.
  test "turns a Going participant back to Interested, as a reschedule does" do
    going = %Participation{event_id: @event_id, person_id: @person, status: :going}

    assert Participation.back_to_interested(going) == {:ok, %{going | status: :interested}}
  end

  # The Event names only those Going, read under the event row's lock, so
  # a reschedule never hands it anyone else: refused rather than turned
  # Interested, a Declined or Withdrawn participant never comes back
  # on the roster through it.
  for status <- [:interested, :declined, :withdrawn] do
    test "refuses to turn back a participant who is #{status}, having no Going to clear" do
      participation = %Participation{
        event_id: @event_id,
        person_id: @person,
        status: unquote(status)
      }

      assert Participation.back_to_interested(participation) == {:error, :not_going}
    end
  end

  defp answer(:interested, event, participation),
    do: Participation.declare_interest(event, @person, participation)

  defp answer(:going, event, participation),
    do: Participation.confirm_attendance(event, @person, participation)

  defp answer(:declined, event, participation),
    do: Participation.decline_participation(event, @person, participation)

  defp answer(:withdrawn, event, participation),
    do: Participation.withdraw_participation(event, @person, participation)

  # The reference: the status after each answer, and what each change of
  # status records, written out by hand. Only Interested and Going are on
  # the roster.
  defp model(answers) do
    Enum.reduce(answers, {nil, []}, fn
      answer, {status, recorded}
      when answer in [:going, :withdrawn] and status in [nil, :declined] ->
        {status, recorded}

      :going, {:withdrawn, recorded} ->
        {:withdrawn, recorded}

      :declined, {:withdrawn, recorded} ->
        {:withdrawn, recorded}

      answer, {answer, recorded} ->
        {answer, recorded}

      answer, {status, recorded} ->
        {answer, recorded ++ records(status, answer)}
    end)
  end

  # Declined from no participation leaves the roster as it was.
  defp records(nil, :declined), do: [fact(:declined)]
  defp records(_status, answer), do: [fact(answer), roster_changed()]

  defp fact(:interested), do: %InterestDeclared{event_id: @event_id, person_id: @person}
  defp fact(:going), do: %AttendanceConfirmed{event_id: @event_id, person_id: @person}
  defp fact(:declined), do: %ParticipationDeclined{event_id: @event_id, person_id: @person}
  defp fact(:withdrawn), do: %ParticipantWithdrew{event_id: @event_id, person_id: @person}

  defp roster_changed, do: %RosterChanged{event_id: @event_id}

  # An event as Event Planning would hold it in each status: a draft has no
  # forum channel, every later status has one.
  defp event(status) do
    %Event{
      id: @event_id,
      discord_server_id: DiscordServerId.new!("1100000000000000001"),
      status: status,
      title: Title.new!("Picnic by the lake"),
      description: Description.new!(""),
      mode: :call_for_interest,
      schedule: nil,
      organizer_ids: [@organizer],
      forum_post: forum_post(status)
    }
  end

  defp forum_post(:draft), do: nil

  defp forum_post(_status),
    do: ForumPostReference.in_forum(ChannelId.new!("1578694137836732426"))

  defp participation(status),
    do: %Participation{event_id: @event_id, person_id: @person, status: status}
end
