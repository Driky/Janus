defmodule Server.Identity.Infrastructure.EctoPersonRepository do
  @moduledoc """
  `Server.Identity.Domain.PersonRepository` over Postgres, in the
  `identity` schema. It maps between the domain's Person and its records,
  `PersonRecord` and `DiscordAccountRecord`.
  """

  @behaviour Server.Identity.Domain.PersonRepository

  import Ecto.Query

  alias Server.Identity.Domain.DiscordAccount
  alias Server.Identity.Domain.DiscordUserId
  alias Server.Identity.Domain.DisplayName
  alias Server.Identity.Domain.Person
  alias Server.Identity.Domain.PersonId
  alias Server.Identity.Infrastructure.DiscordAccountRecord
  alias Server.Identity.Infrastructure.PersonRecord
  alias Server.Repo

  # The one source of new PersonIds: Postgres never makes one up.
  @impl true
  @spec next_id() :: PersonId.t()
  def next_id, do: PersonId.new!(Uniq.UUID.uuid7())

  @impl true
  @spec find_by_discord_user_id(DiscordUserId.t()) :: {:ok, Person.t()} | {:error, :not_found}
  def find_by_discord_user_id(%DiscordUserId{value: discord_user_id}) do
    query =
      from person in PersonRecord,
        join: account in assoc(person, :discord_accounts),
        where: account.discord_user_id == ^discord_user_id,
        preload: :discord_accounts

    case Repo.one(query) do
      nil -> {:error, :not_found}
      record -> {:ok, to_domain(record)}
    end
  end

  # The Person and their Discord accounts, in one transaction.
  @impl true
  @spec add(Person.t()) :: :ok
  def add(%Person{} = person) do
    {:ok, :ok} =
      Repo.transaction(fn ->
        Repo.insert!(%PersonRecord{id: person.id.value, display_name: person.display_name.value})

        for %DiscordAccount{user_id: user_id} <- person.identities do
          Repo.insert!(%DiscordAccountRecord{
            discord_user_id: user_id.value,
            person_id: person.id.value
          })
        end

        :ok
      end)

    :ok
  end

  # Stored values passed the domain's rules when they were written, so they
  # are trusted here.
  defp to_domain(%PersonRecord{} = record) do
    identities =
      for account <- record.discord_accounts,
          do: account.discord_user_id |> DiscordUserId.new!() |> DiscordAccount.new()

    {:ok, person} =
      Person.new(PersonId.new!(record.id), DisplayName.new!(record.display_name), identities)

    person
  end
end
