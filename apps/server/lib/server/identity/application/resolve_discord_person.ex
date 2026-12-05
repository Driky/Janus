defmodule Server.Identity.Application.ResolveDiscordPerson do
  @moduledoc """
  Resolves the Person behind a Discord account, registering one on first
  sight: a member's first interaction with the bot gives them a Person, so
  their history belongs to them, not to a Discord ID.

  A Person already linked to the account comes back unchanged: the display
  name given is used only to register a new one.
  """

  alias Server.Identity.Domain.DiscordAccount
  alias Server.Identity.Domain.DiscordUserId
  alias Server.Identity.Domain.DisplayName
  alias Server.Identity.Domain.Person

  @type input :: %{discord_user_id: String.t(), display_name: String.t()}
  @type result :: %{person: Person.t(), created?: boolean()}

  @doc """
  Runs the use case with `persons`, an implementation of
  `Server.Identity.Domain.PersonRepository`.
  """
  @spec run(module(), input()) :: {:ok, result()}
  def run(persons, %{discord_user_id: discord_user_id, display_name: display_name}) do
    user_id = DiscordUserId.new!(discord_user_id)

    case persons.find_by_discord_user_id(user_id) do
      {:ok, person} -> {:ok, %{person: person, created?: false}}
      {:error, :not_found} -> register(persons, user_id, DisplayName.new!(display_name))
    end
  end

  defp register(persons, user_id, display_name) do
    {:ok, person} = Person.new(persons.next_id(), display_name, [DiscordAccount.new(user_id)])
    :ok = persons.add(person)
    {:ok, %{person: person, created?: true}}
  end
end
