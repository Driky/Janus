defmodule Server.EventPlanning.Domain.Participation do
  @moduledoc """
  The Participation aggregate: one Person's part in one event, identified
  by the two, with its status. Having one, whatever its status, makes the
  Person a participant of the event; the roster is the participants who
  are Interested or Going.

  So far a Person becomes Interested by declaring interest
  (`declare_interest/3`), which puts them on the roster, and a participant
  on it becomes Going, an attendee, by confirming attendance
  (`confirm_attendance/4`) once the event is scheduled; a Going
  participant who declares interest is Interested again, since both are
  RSVP answers. Can't make it is the third answer
  (`decline_participation/4`): anyone who may see a published event that
  still takes interest becomes Declined, a participant off the roster,
  whether or not they had a participation, and comes back the way anyone
  joins, Interested first, then Going. A participant on the roster,
  Interested or Going, withdraws (`withdraw_participation/3`): they become
  Withdrawn, a participant off the roster, and come back on their own the
  same way, Interested first, while the event accepts new attendees (every
  event does until the story that adds that setting, which adds the
  refusal); Can't make it is refused to them, since Declined would let
  them skip that rule and lose that they withdrew. Removed, and the
  plus-ones, join it with the stories that add them.

  A reschedule changes a participation outside these commands: the Event
  decides it (`Server.EventPlanning.Domain.Event.reschedule/4`, whose
  `EventRescheduled` names those whose Going it clears, since their
  confirmation was for the old date), and `back_to_interested/1` is the
  change it makes to each of them, Going back to Interested, stored with
  the event's in one transaction. A later rule on Going (plus-ones, a
  maximum headcount, a waitlist) holds on that path too.

  Every change to the roster (a Person joining it or leaving it, or a
  participant's status changing between Interested and Going) records
  `Server.EventPlanning.Domain.RosterChanged`, after the domain event of
  the change and in the same transaction, so a consumer of the outbox
  reads the fact before the roster change it caused. A consumer that
  follows the roster, as the bot's status card does, needs no other
  domain event, so every function here that changes the roster records
  it, the ones later stories add included.
  """

  alias Server.EventPlanning.Domain.AttendanceConfirmed
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.InterestDeclared
  alias Server.EventPlanning.Domain.ParticipantWithdrew
  alias Server.EventPlanning.Domain.ParticipationDeclined
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.RosterChanged

  @typedoc """
  Where the participant stands: so far Interested or Going, both on the
  roster, or Declined or Withdrawn, off it.
  """
  @type status :: roster_status() | :declined | :withdrawn

  @typedoc "The statuses that put a participant on the roster: Interested and Going."
  @type roster_status :: :interested | :going

  @enforce_keys [:event_id, :person_id, :status]
  defstruct @enforce_keys

  @type t :: %__MODULE__{event_id: EventId.t(), person_id: PersonId.t(), status: status()}

  # The statuses that put a participant on the roster: Interested and
  # Going.
  @roster_statuses [:interested, :going]

  @doc "The statuses that put a participant on the roster: Interested and Going."
  @spec roster_statuses() :: [roster_status(), ...]
  def roster_statuses, do: @roster_statuses

  @doc "Whether `participation` puts its participant on the roster."
  @spec on_roster?(t()) :: boolean()
  def on_roster?(%__MODULE__{status: status}), do: status in @roster_statuses

  @doc """
  Declares the interest of `person_id` in `event`, given the Person's
  participation in it, nil while they have none: the participation it
  leaves them with, Interested, and the domain events it records:
  `InterestDeclared`, then `RosterChanged`, since the Person joins the
  roster, Declined ones coming back to it, or, Going already, goes back to
  Interested, a change of their status on it. A Person already Interested
  stays so and records nothing, so a repeat click is answered as the first
  one was. What `Server.EventPlanning.Domain.Event.takes_interest/1`
  refuses is refused, and nothing is recorded.
  """
  @spec declare_interest(Event.t(), PersonId.t(), t() | nil) ::
          {:ok, t(), [InterestDeclared.t() | RosterChanged.t()]}
          | {:error, :not_published | :no_longer_open}
  def declare_interest(%Event{} = event, %PersonId{} = person_id, participation) do
    with :ok <- Event.takes_interest(event),
         do: interested(event.id, person_id, participation)
  end

  defp interested(event_id, person_id, nil) do
    participation = %__MODULE__{event_id: event_id, person_id: person_id, status: :interested}

    recorded = [
      %InterestDeclared{event_id: event_id, person_id: person_id},
      %RosterChanged{event_id: event_id}
    ]

    {:ok, participation, recorded}
  end

  defp interested(
         event_id,
         person_id,
         %__MODULE__{event_id: event_id, person_id: person_id, status: :interested} =
           participation
       ),
       do: {:ok, participation, []}

  # Going, or Declined or Withdrawn, back on the roster. One who withdrew
  # comes back on their own only while the event accepts new attendees,
  # which every event does until the story that adds that setting adds the
  # refusal.
  defp interested(
         event_id,
         person_id,
         %__MODULE__{event_id: event_id, person_id: person_id, status: status} = participation
       )
       when status in [:going, :declined, :withdrawn] do
    recorded = [
      %InterestDeclared{event_id: event_id, person_id: person_id},
      %RosterChanged{event_id: event_id}
    ]

    {:ok, %{participation | status: :interested}, recorded}
  end

  @doc """
  Confirms the attendance of `person_id` at `event`, given their
  participation in it, nil while they have none: the participation it
  leaves them with, Going, and the domain events it records:
  `AttendanceConfirmed`, then `RosterChanged`, since their status on the
  roster changes from Interested. A participant already Going stays so and
  records nothing, so a repeat click is answered as the first one was,
  whatever date its button was drawn for, a reschedule having turned
  everyone Going back to Interested. Refused, recording nothing, in this
  order: what `Server.EventPlanning.Domain.Event.takes_going/1` refuses
  (a draft, an event no longer open, one not scheduled yet), then, for a
  participant not Going yet, given
  `seen_schedule_event_version:`, the number of the date the member's
  button was drawn for, a date that changed since (`:date_changed`, see
  `Server.EventPlanning.Domain.Event.answers_current_date/2`), then a
  Person who is not on the roster (`:not_on_roster`), with no
  participation, Declined or Withdrawn: anyone joins it as Interested
  first, one who declined or withdrew included.
  """
  @spec confirm_attendance(Event.t(), PersonId.t(), t() | nil,
          seen_schedule_event_version: pos_integer() | nil
        ) ::
          {:ok, t(), [AttendanceConfirmed.t() | RosterChanged.t()]}
          | {:error,
             :not_published | :no_longer_open | :not_scheduled | :date_changed | :not_on_roster}
  def confirm_attendance(%Event{} = event, %PersonId{} = person_id, participation, options \\ []) do
    with :ok <- Event.takes_going(event),
         :ok <- answers_current_date(event, participation, :going, options),
         do: going(event.id, person_id, participation)
  end

  # A participant already in the status the answer asks for is answered as
  # the harmless repeat it is, whatever date the button was drawn for: a
  # reschedule turns everyone Going back to Interested, so one Going now
  # confirmed the current date, and one Declined is off the roster
  # whatever the date.
  defp answers_current_date(_event, %__MODULE__{status: status}, status, _options), do: :ok

  defp answers_current_date(event, _participation, _status, options),
    do: Event.answers_current_date(event, options[:seen_schedule_event_version])

  # Anyone joins as Interested first: a Person with no participation is not
  # on the roster, and neither is a participant who declined or withdrew,
  # who comes back Interested first.
  defp going(_event_id, _person_id, nil), do: {:error, :not_on_roster}

  defp going(
         event_id,
         person_id,
         %__MODULE__{event_id: event_id, person_id: person_id, status: status}
       )
       when status in [:declined, :withdrawn],
       do: {:error, :not_on_roster}

  defp going(
         event_id,
         person_id,
         %__MODULE__{event_id: event_id, person_id: person_id, status: :interested} =
           participation
       ) do
    recorded = [
      %AttendanceConfirmed{event_id: event_id, person_id: person_id},
      %RosterChanged{event_id: event_id}
    ]

    {:ok, %{participation | status: :going}, recorded}
  end

  defp going(
         event_id,
         person_id,
         %__MODULE__{event_id: event_id, person_id: person_id, status: :going} = participation
       ),
       do: {:ok, participation, []}

  @doc """
  Turns the Going `participation` back to Interested, in its place on the
  roster, as a reschedule does to every participant whose Going it clears
  (see the moduledoc): the participation it leaves them with. It records
  no domain event of its own: the reschedule's `EventRescheduled` names
  them, and its `RosterChanged` follows. Only a participant Going has a
  confirmation to clear: any other status is refused (`:not_going`).
  """
  @spec back_to_interested(t()) :: {:ok, t()} | {:error, :not_going}
  def back_to_interested(%__MODULE__{status: :going} = participation),
    do: {:ok, %{participation | status: :interested}}

  def back_to_interested(%__MODULE__{}), do: {:error, :not_going}

  @doc """
  Declines the participation of `person_id` in `event`, given their
  participation in it, nil while they have none: the participation it
  leaves them with, Declined, and the domain events it records:
  `ParticipationDeclined` alone for a Person with no participation, who
  never was on the roster, and `ParticipationDeclined`, then
  `RosterChanged`, for a participant Interested or Going, who leaves it.
  A Person already Declined stays so and records nothing, so a repeat
  click is answered as the first one was, whatever date its button was
  drawn for. Refused, recording nothing, in this order: what
  `Server.EventPlanning.Domain.Event.takes_decline/1` refuses, then, for
  a Person not Declined yet, given `seen_schedule_event_version:`, the number of the
  date the member's button was drawn for, a date that changed since
  (`:date_changed`, see
  `Server.EventPlanning.Domain.Event.answers_current_date/2`), then a
  participant who withdrew (`:withdrawn`): Declined would
  let them skip the rule that one who withdrew comes back on their own
  only while the event accepts new attendees, since a Declined Person may
  declare interest at any time, and would lose that they withdrew, which
  keeps their expense shares.
  """
  @spec decline_participation(Event.t(), PersonId.t(), t() | nil,
          seen_schedule_event_version: pos_integer() | nil
        ) ::
          {:ok, t(), [ParticipationDeclined.t() | RosterChanged.t()]}
          | {:error, :not_published | :no_longer_open | :date_changed | :withdrawn}
  def decline_participation(
        %Event{} = event,
        %PersonId{} = person_id,
        participation,
        options \\ []
      ) do
    with :ok <- Event.takes_decline(event),
         :ok <- answers_current_date(event, participation, :declined, options),
         do: declined(event.id, person_id, participation)
  end

  # A Person who never was on the roster leaves the roster as it was.
  defp declined(event_id, person_id, nil) do
    participation = %__MODULE__{event_id: event_id, person_id: person_id, status: :declined}
    {:ok, participation, [%ParticipationDeclined{event_id: event_id, person_id: person_id}]}
  end

  defp declined(
         event_id,
         person_id,
         %__MODULE__{event_id: event_id, person_id: person_id, status: status} = participation
       )
       when status in @roster_statuses do
    recorded = [
      %ParticipationDeclined{event_id: event_id, person_id: person_id},
      %RosterChanged{event_id: event_id}
    ]

    {:ok, %{participation | status: :declined}, recorded}
  end

  defp declined(
         event_id,
         person_id,
         %__MODULE__{event_id: event_id, person_id: person_id, status: :declined} =
           participation
       ),
       do: {:ok, participation, []}

  defp declined(
         event_id,
         person_id,
         %__MODULE__{event_id: event_id, person_id: person_id, status: :withdrawn}
       ),
       do: {:error, :withdrawn}

  @doc """
  Withdraws `person_id` from `event`, given their participation in it:
  the participation it leaves them with, Withdrawn, and the domain events
  it records: `ParticipantWithdrew`, then `RosterChanged`, since they leave
  the roster. A participant already Withdrawn stays so and records
  nothing, so a repeat click is answered as the first one was.
  """
  @spec withdraw_participation(Event.t(), PersonId.t(), t() | nil) ::
          {:ok, t(), [ParticipantWithdrew.t() | RosterChanged.t()]}
          | {:error, :not_published | :no_longer_open | :not_on_roster}
  def withdraw_participation(%Event{} = event, %PersonId{} = person_id, participation) do
    with :ok <- Event.takes_withdrawal(event),
         do: withdrawn(event.id, person_id, participation)
  end

  # Withdrawing is leaving the roster: a Person who never joined it has
  # nothing to withdraw from, and a participant who declined already left
  # it, their Can't make it kept as it is.
  defp withdrawn(_event_id, _person_id, nil), do: {:error, :not_on_roster}

  defp withdrawn(
         event_id,
         person_id,
         %__MODULE__{event_id: event_id, person_id: person_id, status: :declined}
       ),
       do: {:error, :not_on_roster}

  defp withdrawn(
         event_id,
         person_id,
         %__MODULE__{event_id: event_id, person_id: person_id, status: status} = participation
       )
       when status in @roster_statuses do
    recorded = [
      %ParticipantWithdrew{event_id: event_id, person_id: person_id},
      %RosterChanged{event_id: event_id}
    ]

    {:ok, %{participation | status: :withdrawn}, recorded}
  end

  defp withdrawn(
         event_id,
         person_id,
         %__MODULE__{event_id: event_id, person_id: person_id, status: :withdrawn} =
           participation
       ),
       do: {:ok, participation, []}
end
