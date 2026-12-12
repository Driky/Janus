defmodule Server.Identity do
  @moduledoc """
  The Identity and Access bounded context: who a person is, independent of
  Discord, and the identities linked to them. Every other context asks it
  who is acting.

  This module is the context's public API, the one the web layer calls. Its
  layers are the sub-boundaries `Server.Identity.Domain`,
  `Server.Identity.Application` and `Server.Identity.Infrastructure` (see
  `Server.Layer`). Its tables live in the Postgres schema `identity`.

  The actor `discord_server_admin?/2` takes comes from
  `resolve_discord_person/1`, which trusts the Discord server and admin
  rights it is given: it does not know which client stated them. The web
  layer passes them only from the bot's API token, the one client that
  reads Discord interactions, through the plug
  `ServerWeb.RequireBotForDiscordServer`, which every controller action
  whose request body carries a Discord server must run. Other contexts
  must not build an actor from their own input.
  `Server.Identity.Domain.Actor` is exported so the web layer can read the
  actor this API returns, which exposes its constructors too; they are
  not a way to grant admin rights.
  """

  # Interface code may use domain types, never the layers' modules that act
  # on them. The web layer reads the Person this API returns, made up of
  # Domain.Person and Domain.PersonId, and the Domain.Actor it returns with
  # it, which discord_server_admin?/2 takes. It checks a request's Discord
  # user ID and Discord server ID with Domain.DiscordUserId's and
  # Domain.DiscordServerId's pattern/0, refusing them with their rule/0, and
  # builds the Discord server ID discord_server_admin?/2 takes with the
  # latter.
  use Boundary,
    deps: [Server.Repo],
    exports: [
      Domain.Actor,
      Domain.DiscordServerId,
      Domain.DiscordUserId,
      Domain.Person,
      Domain.PersonId
    ]

  alias Server.Identity.Application.DiscordAccountOfPerson
  alias Server.Identity.Application.PersonExists
  alias Server.Identity.Application.PersonIdForDiscordUser
  alias Server.Identity.Application.PersonsById
  alias Server.Identity.Application.RememberTimeZone
  alias Server.Identity.Application.ResolveDiscordPerson
  alias Server.Identity.Application.TimeZoneForDiscordUser
  alias Server.Identity.Domain.Actor
  alias Server.Identity.Domain.DiscordServerId
  alias Server.Identity.Domain.RoleCheck
  alias Server.Identity.Infrastructure.EctoPersonRepository

  @doc """
  The Person behind a Discord account, registered on first sight with the
  display name given, with who acts where (the actor) and the roles the
  role check gives them in the Discord server they act in; see
  `Server.Identity.Application.ResolveDiscordPerson`.
  """
  @spec resolve_discord_person(ResolveDiscordPerson.input()) ::
          {:ok, ResolveDiscordPerson.result()} | {:error, ResolveDiscordPerson.error()}
  def resolve_discord_person(input), do: ResolveDiscordPerson.run(EctoPersonRepository, input)

  @doc """
  The role check every context gates on: whether `actor`, as resolved by
  `resolve_discord_person/1`, is Discord server admin of the Discord server
  `discord_server_id`. Only admin rights Discord stated for the Discord
  server they act in count; see `Server.Identity.Domain.RoleCheck`.
  """
  @spec discord_server_admin?(Actor.t(), DiscordServerId.t()) :: boolean()
  defdelegate discord_server_admin?(actor, discord_server_id), to: RoleCheck

  @doc """
  The Persons with the PersonIds `person_ids`, in that order; see
  `Server.Identity.Application.PersonsById`.
  """
  @spec persons([String.t()]) :: [Server.Identity.Domain.Person.t()]
  def persons(person_ids), do: PersonsById.run(EctoPersonRepository, person_ids)

  @doc """
  The Discord user ID of the Discord account linked to the Person with the
  PersonId `person_id`, nil for a Person with none (a web-only Person),
  with the display name they go by, or `:not_found` when no Person has
  it; see `Server.Identity.Application.DiscordAccountOfPerson`.
  """
  @spec discord_account_of_person(String.t()) ::
          {:ok, DiscordAccountOfPerson.account()} | {:error, :not_found}
  def discord_account_of_person(person_id),
    do: DiscordAccountOfPerson.run(EctoPersonRepository, person_id)

  @doc "Whether a Person has the PersonId `person_id`, a string."
  @spec person_exists?(String.t()) :: boolean()
  def person_exists?(person_id), do: PersonExists.run(EctoPersonRepository, person_id)

  @doc """
  The time zone the Person linked to the Discord account `discord_user_id`
  remembers, or nil when no Person is linked to it or theirs remembers
  none. It registers nobody.
  """
  @spec time_zone_for_discord_user(String.t()) :: {:ok, String.t() | nil}
  def time_zone_for_discord_user(discord_user_id),
    do: TimeZoneForDiscordUser.run(EctoPersonRepository, discord_user_id)

  @doc """
  The PersonId of the Person linked to the Discord account
  `discord_user_id`, or `:not_found` when no Person is. It registers
  nobody.
  """
  @spec person_id_for_discord_user(String.t()) :: {:ok, String.t()} | {:error, :not_found}
  def person_id_for_discord_user(discord_user_id),
    do: PersonIdForDiscordUser.run(EctoPersonRepository, discord_user_id)

  @doc """
  Remembers `time_zone`, an IANA zone name, as the zone the Person with the
  PersonId `person_id` lives in, replacing the one they remember, or, with
  `:keep`, only when they remember none; see
  `Server.Identity.Application.RememberTimeZone`.
  """
  @spec remember_time_zone(String.t(), String.t(), RememberTimeZone.when_remembered()) ::
          :ok | {:error, RememberTimeZone.error()}
  def remember_time_zone(person_id, time_zone, when_remembered \\ :replace),
    do: RememberTimeZone.run(EctoPersonRepository, person_id, time_zone, when_remembered)
end
