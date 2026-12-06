defmodule Server.Identity.Application.ActorForPerson do
  @moduledoc """
  Says who acts, and where, for a request that names its acting Person by
  PersonId, as the event endpoints do: the Person, acting in the Discord
  server the request states with the admin rights Discord states there,
  or outside any server when it states none. Nothing about admin rights
  is stored.

  It trusts the Discord server and admin rights it is given, as
  `Server.Identity.Application.ResolveDiscordPerson` does: the web layer
  passes them only from the bot's API token.
  """

  alias Server.Identity.Domain.Actor
  alias Server.Identity.Domain.DiscordServerId
  alias Server.Identity.Domain.PersonId

  @typedoc """
  The Discord server the Person acts in, and whether Discord grants them
  admin rights there.
  """
  @type server :: %{discord_server_id: String.t(), administrator: boolean()}

  @doc """
  Runs the use case with `persons`, an implementation of
  `Server.Identity.Domain.PersonRepository`.
  """
  @spec run(module(), String.t(), server() | nil) :: {:ok, Actor.t()}
  def run(_persons, person_id, nil), do: {:ok, Actor.outside_server(PersonId.new!(person_id))}

  def run(_persons, person_id, server) do
    {:ok,
     Actor.in_server(
       PersonId.new!(person_id),
       DiscordServerId.new!(server.discord_server_id),
       server.administrator
     )}
  end
end
