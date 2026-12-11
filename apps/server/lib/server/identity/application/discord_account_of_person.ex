defmodule Server.Identity.Application.DiscordAccountOfPerson do
  @moduledoc """
  The Discord user ID of the Discord account linked to a Person, or nil
  for a Person with none, such as a web-only Person, with the display
  name they go by. Other contexts name Persons by PersonId only, and the
  bot needs the account to mention the Person in Discord, such as when it
  makes a Person who declared interest follow the event's post, and the
  display name to name one it cannot mention, such as a participant who
  withdrew, named to the organizers.
  """

  alias Server.Identity.Domain.Person
  alias Server.Identity.Domain.PersonId

  @typedoc """
  The Discord user ID of the Person's Discord account, nil for none, and
  the display name they go by.
  """
  @type account :: %{discord_user_id: String.t() | nil, display_name: String.t()}

  @doc """
  Runs the use case with `persons`, an implementation of
  `Server.Identity.Domain.PersonRepository`. A PersonId no Person has (a
  merge of two Persons, `PersonsMerged`, will leave one gone), or a value
  that is no PersonId, names no Person: `:not_found`.
  """
  @spec run(module(), term()) :: {:ok, account()} | {:error, :not_found}
  def run(persons, person_id) do
    with {:ok, person_id} <- PersonId.new(person_id),
         {:ok, person} <- persons.fetch(person_id) do
      {:ok,
       %{
         discord_user_id: discord_user_id(Person.discord_account(person)),
         display_name: person.display_name.value
       }}
    else
      _no_person -> {:error, :not_found}
    end
  end

  defp discord_user_id(nil), do: nil
  defp discord_user_id(account), do: account.user_id.value
end
