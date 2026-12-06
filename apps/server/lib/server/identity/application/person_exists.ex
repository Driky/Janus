defmodule Server.Identity.Application.PersonExists do
  @moduledoc """
  Whether a Person has a given PersonId. Every other context names Persons
  by their PersonId, never by a Discord ID, so a request that names one
  is checked against this before anything is done for that Person.
  """

  alias Server.Identity.Domain.PersonId

  @doc """
  Runs the use case with `persons`, an implementation of
  `Server.Identity.Domain.PersonRepository`. A value that is no PersonId
  names no Person.
  """
  @spec run(module(), term()) :: boolean()
  def run(persons, person_id) do
    case PersonId.new(person_id) do
      {:ok, person_id} -> persons.exists?(person_id)
      {:error, {:invalid, _message}} -> false
    end
  end
end
