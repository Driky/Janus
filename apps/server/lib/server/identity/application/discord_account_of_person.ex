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
  `Server.Identity.Domain.PersonRepository`.
  """
  @spec run(module(), String.t()) :: {:ok, String.t()}
  def run(persons, person_id) do
    {:ok, person} = persons.fetch(PersonId.new!(person_id))
    {:ok, Person.discord_account(person).user_id.value}
  end
end
