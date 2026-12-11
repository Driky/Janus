defmodule Server.EventPlanning.Domain.ParticipationRepository do
  @moduledoc """
  Where participations are kept, one per event and Person. The
  infrastructure layer implements it over Postgres; the use cases reach
  storage only through it.
  """

  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.InterestDeclared
  alias Server.EventPlanning.Domain.Participation
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.RosterChanged

  @doc "The participation of the Person in the event, if they have one."
  @callback fetch(EventId.t(), PersonId.t()) :: {:ok, Participation.t()} | {:error, :not_found}

  @doc """
  The participations the Person has in the events, in no order, none for
  an event they have none in.
  """
  @callback of_person(PersonId.t(), [EventId.t()]) :: [Participation.t()]

  @doc """
  The participations of the event on its roster (so far the Interested
  ones), in the order their participants joined the event: the order the
  participations were stored in, those stored at the same instant by
  PersonId.
  """
  @callback roster(EventId.t()) :: [Participation.t()]

  @doc """
  How many participations the event has in each status, a status none
  has left out.
  """
  @callback count_by_status(EventId.t()) :: %{Participation.status() => pos_integer()}

  @doc """
  Stores a new participation and the domain events declaring it recorded,
  all or nothing. Refused when the Person already has a participation in
  the event, which happens when two declarations race: nothing is stored
  then, and the caller reads the one stored first. Refused too when the
  event, as stored when the participation is, no longer takes interest
  (`:no_longer_open`), which happens when it was cancelled after the caller
  read it: nothing is stored then either.
  """
  @callback add(Participation.t(), [InterestDeclared.t() | RosterChanged.t()]) ::
              :ok | {:error, :participation_exists | :no_longer_open}
end
