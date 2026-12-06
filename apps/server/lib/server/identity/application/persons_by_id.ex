defmodule Server.Identity.Application.PersonsById do
  @moduledoc """
  The Persons named by PersonIds, in the order asked, for a client that
  writes who they are, such as an event's organizers with their display
  names and Discord accounts. Other contexts name Persons by PersonId only.
  """

  alias Server.Identity.Domain.Person
  alias Server.Identity.Domain.PersonId

  @doc """
  Runs the use case with `persons`, an implementation of
  `Server.Identity.Domain.PersonRepository`.
  """
  @spec run(module(), [String.t()]) :: [Person.t()]
  def run(persons, person_ids) do
    for person_id <- person_ids do
      {:ok, person} = persons.fetch(PersonId.new!(person_id))
      person
    end
  end
end
