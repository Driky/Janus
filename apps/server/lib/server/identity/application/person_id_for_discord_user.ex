defmodule Server.Identity.Application.PersonIdForDiscordUser do
  @moduledoc """
  The PersonId of the Person linked to a Discord account, if any. It
  registers nobody: the bot asks before it resolves the member's Person,
  to read the draft a member drafts again from while it opens their form.
  """

  alias Server.Identity.Domain.DiscordUserId
  alias Server.Identity.Domain.Person

  @doc """
  Runs the use case with `persons`, an implementation of
  `Server.Identity.Domain.PersonRepository`. A value that is no Discord user
  ID names no Person.
  """
  @spec run(module(), term()) :: {:ok, String.t()} | {:error, :not_found}
  def run(persons, discord_user_id) do
    with {:ok, user_id} <- DiscordUserId.new(discord_user_id),
         {:ok, %Person{id: person_id}} <- persons.find_by_discord_user_id(user_id) do
      {:ok, person_id.value}
    else
      _no_person -> {:error, :not_found}
    end
  end
end
