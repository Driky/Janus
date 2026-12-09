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

  @doc "The participation of the Person in the event, if they have one."
  @callback fetch(EventId.t(), PersonId.t()) :: {:ok, Participation.t()} | {:error, :not_found}

  @doc """
  Stores a new participation and the domain events declaring it recorded,
  all or nothing.
  """
  @callback add(Participation.t(), [InterestDeclared.t()]) :: :ok
end
