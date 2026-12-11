defmodule Server.Identity.Application.DiscordAccountOfPerson do
  @moduledoc """
  The Discord user ID of the Discord account linked to a Person. Other
  contexts name Persons by PersonId only, and the bot needs the account to
  mention the Person in Discord, such as when it makes a Person who
  declared interest follow the event's post.
  """

  alias Server.Identity.Domain.Person
  alias Server.Identity.Domain.PersonId

  @doc """
  Runs the use case with `persons`, an implementation of
  `Server.Identity.Domain.PersonRepository`. A PersonId no Person has (a
  merge of two Persons, `PersonsMerged`, will leave one gone), or a value
  that is no PersonId, names no Person: `:not_found`.
  """
  @spec run(module(), term()) :: {:ok, String.t()} | {:error, :not_found}
  def run(persons, person_id) do
    with {:ok, person_id} <- PersonId.new(person_id),
         {:ok, person} <- persons.fetch(person_id) do
      {:ok, Person.discord_account(person).user_id.value}
    else
      _no_person -> {:error, :not_found}
    end
  end
end
