defmodule Server.Identity.Domain.PersonRepository do
  @moduledoc """
  Where Persons are kept. The infrastructure layer implements it over
  Postgres; the use cases reach storage only through it.
  """

  alias Server.Identity.Domain.DiscordUserId
  alias Server.Identity.Domain.Person
  alias Server.Identity.Domain.PersonId

  @doc "A new, unused PersonId, so a Person has its ID before it is stored."
  @callback next_id() :: PersonId.t()

  @doc "The Person the Discord account is linked to, if any."
  @callback find_by_discord_user_id(DiscordUserId.t()) :: {:ok, Person.t()} | {:error, :not_found}

  @doc """
  Stores a new Person with their identities, all or nothing. Refused when
  one of their Discord accounts is already linked to a Person, which happens
  when two first interactions of the same member race: nothing is stored
  then.
  """
  @callback add(Person.t()) :: :ok | {:error, :discord_account_taken}

  @doc "Whether a Person has the ID."
  @callback exists?(PersonId.t()) :: boolean()

  @doc "The Person with the ID, if any."
  @callback fetch(PersonId.t()) :: {:ok, Person.t()} | {:error, :not_found}

  @doc """
  The Persons with the IDs, in no given order, read in one go. An ID no
  Person has is left out.
  """
  @callback fetch_all([PersonId.t()]) :: [Person.t()]

  @doc "Stores the preferences of a stored Person, such as their time zone."
  @callback save_preferences(Person.t()) :: :ok
end
