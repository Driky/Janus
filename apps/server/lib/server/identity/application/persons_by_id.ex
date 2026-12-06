defmodule Server.Identity.Application.PersonsById do
  @moduledoc """
  The Persons named by PersonIds, in the order asked, for a client that
  writes who they are, such as an event's organizers with their display
  names and Discord accounts. Other contexts name Persons by PersonId only,
  and keep one whatever becomes of the Person: a PersonId no Person has
  any more (a merge of two Persons, `PersonsMerged`, will leave one gone)
  is left out, and the caller, which knows what it asked, says so. All
  of them are read in one go.
  """

  alias Server.Identity.Domain.Person
  alias Server.Identity.Domain.PersonId

  @doc """
  Runs the use case with `persons`, an implementation of
  `Server.Identity.Domain.PersonRepository`.
  """
  @spec run(module(), [String.t()]) :: [Person.t()]
  def run(persons, person_ids) do
    found =
      person_ids
      |> Enum.map(&PersonId.new!/1)
      |> persons.fetch_all()
      |> Map.new(&{&1.id.value, &1})

    for person_id <- person_ids, Map.has_key?(found, person_id), do: Map.fetch!(found, person_id)
  end
end
