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
  alias Server.Identity.Domain.TimeZone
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

  # The Person and their Discord accounts, in one transaction. The Discord
  # user ID is the accounts' key, so it decides a race between two first
  # interactions: the insert that comes second waits for the first one's
  # transaction, then skips its row, and this one returns an error, which
  # rolls its transaction back, so the losing Person is never stored.
  # ON CONFLICT DO NOTHING rather than catching the unique violation keeps
  # the transaction usable until the rollback.
  @impl true
  @spec add(Person.t()) :: :ok | {:error, :discord_account_taken}
  def add(%Person{} = person) do
    result =
      Repo.transact(fn ->
        now = DateTime.utc_now()

        Repo.insert!(%PersonRecord{
          id: person.id.value,
          display_name: person.display_name.value,
          inserted_at: now,
          updated_at: now
        })

        accounts =
          for %DiscordAccount{user_id: user_id} <- person.identities do
            %{
              discord_user_id: user_id.value,
              person_id: person.id.value,
              inserted_at: now,
              updated_at: now
            }
          end

        linked = length(accounts)

        case Repo.insert_all(DiscordAccountRecord, accounts,
               on_conflict: :nothing,
               conflict_target: [:discord_user_id]
             ) do
          {^linked, nil} -> {:ok, :stored}
          {_fewer, nil} -> {:error, :discord_account_taken}
        end
      end)

    case result do
      {:ok, :stored} -> :ok
      {:error, :discord_account_taken} -> {:error, :discord_account_taken}
    end
  end

  @impl true
  @spec exists?(PersonId.t()) :: boolean()
  def exists?(%PersonId{value: person_id}),
    do: Repo.exists?(from person in PersonRecord, where: person.id == ^person_id)

  @impl true
  @spec fetch(PersonId.t()) :: {:ok, Person.t()} | {:error, :not_found}
  def fetch(%PersonId{value: person_id}) do
    query =
      from person in PersonRecord, where: person.id == ^person_id, preload: :discord_accounts

    case Repo.one(query) do
      nil -> {:error, :not_found}
      record -> {:ok, to_domain(record)}
    end
  end

  @impl true
  @spec fetch_all([PersonId.t()]) :: [Person.t()]
  def fetch_all(person_ids) do
    ids = Enum.map(person_ids, & &1.value)

    # The accounts come in the same query, joined, so a whole event's
    # organizers cost one round trip.
    query =
      from person in PersonRecord,
        left_join: account in assoc(person, :discord_accounts),
        where: person.id in ^ids,
        preload: [discord_accounts: account]

    query |> Repo.all() |> Enum.map(&to_domain/1)
  end

  @impl true
  @spec save_preferences(Person.t()) :: :ok
  def save_preferences(%Person{} = person) do
    time_zone = if person.time_zone, do: person.time_zone.name

    {1, nil} =
      Repo.update_all(
        from(record in PersonRecord, where: record.id == ^person.id.value),
        set: [time_zone: time_zone, updated_at: DateTime.utc_now()]
      )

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

    case record.time_zone do
      nil -> person
      time_zone -> Person.remember_time_zone(person, TimeZone.new!(time_zone))
    end
  end
end
