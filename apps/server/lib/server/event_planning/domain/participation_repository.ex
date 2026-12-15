defmodule Server.EventPlanning.Domain.ParticipationRepository do
  @moduledoc """
  Where participations are kept, one per event and Person. The
  infrastructure layer implements it over Postgres; the use cases reach
  storage only through it.
  """

  alias Server.EventPlanning.Domain.AttendanceConfirmed
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.InterestDeclared
  alias Server.EventPlanning.Domain.ParticipantWithdrew
  alias Server.EventPlanning.Domain.Participation
  alias Server.EventPlanning.Domain.ParticipationDeclined
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.RosterChanged

  @typedoc """
  What a write may be conditioned on, besides the event taking the new
  status: `seen_schedule_event_version:`, the number of the date the
  change was decided for (see
  `Server.EventPlanning.Domain.Event.answers_current_date/2`), refused as
  `:date_changed` once the stored event's differs, nothing being stored.
  Nil is a button with no number, which answers only the date publishing
  set, so it is refused the same way once a set date or a reschedule
  changed that date. Left out, the change was decided for no date, as an
  interest or a withdrawal is, and no date refuses it.
  """
  @type write_options :: [seen_schedule_event_version: pos_integer() | nil]

  @doc "The participation of the Person in the event, if they have one."
  @callback fetch(EventId.t(), PersonId.t()) :: {:ok, Participation.t()} | {:error, :not_found}

  @doc """
  The participations the Person has in the events, in no order, none for
  an event they have none in.
  """
  @callback of_person(PersonId.t(), [EventId.t()]) :: [Participation.t()]

  @doc """
  The participations of the event on its roster, the Interested and the
  Going ones, in the order their participants joined the roster, a
  participant who declined and came back counting from their return,
  those who joined at the same instant by PersonId.
  """
  @callback roster(EventId.t()) :: [Participation.t()]

  @doc """
  How many participations the event has in each status, a status none
  has left out.
  """
  @callback count_by_status(EventId.t()) :: %{Participation.status() => pos_integer()}

  @doc """
  Stores a new participation and the domain events recorded with it, all
  or nothing: a declaration of interest's, or a decline's. Refused when
  the Person already has a participation in the event, which happens when
  two answers of theirs race: nothing is stored then, and the caller reads
  the one stored first. Refused too when the event, as stored when the
  participation is, no longer takes its status (`:no_longer_open`), which
  happens when it was cancelled, or took place, after the caller read it:
  nothing is stored then either; and, as `options` say
  (`t:write_options/0`), when its date changed since the participation
  was decided (`:date_changed`).
  """
  @callback add(
              Participation.t(),
              [InterestDeclared.t() | ParticipationDeclined.t() | RosterChanged.t()],
              write_options()
            ) ::
              :ok | {:error, :participation_exists | :no_longer_open | :date_changed}

  @doc """
  Stores the new status of a participation already stored, which it held
  as `from` when the caller read it, and the domain events of the change
  recorded, all or nothing. Refused when the stored participation is no
  longer in `from` (`:status_changed`), which happens when two changes of
  it race: nothing is stored then, and the caller reads the one stored
  first. Refused too when the event, as stored when the change is, no
  longer takes the new status (`:no_longer_open`), which happens when it
  was cancelled, or took place, after the caller read it: nothing is
  stored then either; and, as `options` say (`t:write_options/0`), when
  its date changed since the change was decided (`:date_changed`).
  """
  @callback update(
              Participation.t(),
              from :: Participation.status(),
              [
                InterestDeclared.t()
                | AttendanceConfirmed.t()
                | ParticipationDeclined.t()
                | ParticipantWithdrew.t()
                | RosterChanged.t()
              ],
              write_options()
            ) :: :ok | {:error, :status_changed | :no_longer_open | :date_changed}
end
