defmodule Server.Identity.Application.ActorForPerson do
  @moduledoc """
  Says who acts, and where, for a request that names its acting Person by
  PersonId, as the event endpoints do: the Person, acting in the Discord
  server the request states with the admin rights Discord states there,
  or outside any Discord server when it states none. Nothing about admin
  rights is stored.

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

  @typedoc """
  Why nobody acts: no Person has the PersonId, or the Discord server's ID
  breaks its rule, named by the path of keys to it.
  """
  @type error :: :person_not_found | {:invalid, [atom(), ...], message :: String.t()}

  @doc """
  Runs the use case with `persons`, an implementation of
  `Server.Identity.Domain.PersonRepository`. A PersonId no Person has
  is refused (`:person_not_found`).
  """
  @spec run(module(), String.t(), server() | nil) ::
          {:ok, Actor.t()} | {:error, error()}
  def run(persons, person_id, server) do
    with {:ok, person_id} <- person_id(persons, person_id),
         {:ok, acting_in} <- acting_in(server),
         do: {:ok, actor(person_id, acting_in)}
  end

  defp acting_in(nil), do: {:ok, nil}

  defp acting_in(server) do
    case DiscordServerId.new(server.discord_server_id) do
      {:ok, discord_server_id} ->
        {:ok, {discord_server_id, server.administrator}}

      {:error, {:invalid, message}} ->
        {:error, {:invalid, [:server, :discord_server_id], message}}
    end
  end

  # A value that is no PersonId names no Person.
  defp person_id(persons, person_id) do
    with {:ok, person_id} <- PersonId.new(person_id),
         true <- persons.exists?(person_id) do
      {:ok, person_id}
    else
      _no_person -> {:error, :person_not_found}
    end
  end

  defp actor(person_id, nil), do: Actor.outside_server(person_id)

  defp actor(person_id, {discord_server_id, administrator?}),
    do: Actor.in_server(person_id, discord_server_id, administrator?)
end
