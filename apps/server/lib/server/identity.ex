defmodule Server.Identity do
  @moduledoc """
  The Identity and Access bounded context: who a person is, independent of
  Discord, and the identities linked to them. Every other context asks it
  who is acting.

  This module is the context's public API, the one the web layer calls. Its
  layers are the sub-boundaries `Server.Identity.Domain`,
  `Server.Identity.Application` and `Server.Identity.Infrastructure` (see
  `Server.Layer`). Its tables live in the Postgres schema `identity`.
  """

  # Interface code may use domain types, never the layers' modules that act
  # on them. The web layer reads the Person this API returns, made up of
  # Domain.Person and Domain.PersonId, and checks a request's Discord user
  # ID with Domain.DiscordUserId's pattern/0, refusing it with its rule/0.
  use Boundary,
    deps: [Server.Repo],
    exports: [Domain.DiscordUserId, Domain.Person, Domain.PersonId]

  alias Server.Identity.Application.ResolveDiscordPerson
  alias Server.Identity.Infrastructure.EctoPersonRepository

  @doc """
  The Person behind a Discord account, registered on first sight with the
  display name given; see `Server.Identity.Application.ResolveDiscordPerson`.
  """
  @spec resolve_discord_person(ResolveDiscordPerson.input()) ::
          {:ok, ResolveDiscordPerson.result()} | {:error, ResolveDiscordPerson.error()}
  def resolve_discord_person(input), do: ResolveDiscordPerson.run(EctoPersonRepository, input)
end
