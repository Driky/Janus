defmodule Server.Identity.Domain.RoleCheck do
  @moduledoc """
  The role checks of the Identity and Access context: which roles an actor
  holds. Every other context asks them, through `Server.Identity`, instead
  of reading Discord's rights itself.
  """

  alias Server.Identity.Domain.Actor
  alias Server.Identity.Domain.DiscordServerId

  @typedoc """
  A role an actor holds in the Discord server they act in. `:server_admin`
  is the Discord server admin role; it keeps the name of the API's role
  value `server_admin`, which clients already read.
  """
  @type server_role :: :server_admin

  @doc "The roles `actor` holds in the Discord server they act in."
  @spec roles(Actor.t()) :: [server_role()]
  def roles(%Actor{discord_server_id: nil}), do: []

  def roles(%Actor{discord_server_id: discord_server_id} = actor) do
    if discord_server_admin?(actor, discord_server_id), do: [:server_admin], else: []
  end

  @doc """
  Whether `actor` is Discord server admin of the Discord server
  `discord_server_id`.
  """
  @spec discord_server_admin?(Actor.t(), DiscordServerId.t()) :: boolean()
  def discord_server_admin?(
        %Actor{discord_server_id: discord_server_id, administrator?: administrator?},
        %DiscordServerId{} = discord_server_id
      ),
      do: administrator?

  def discord_server_admin?(%Actor{}, %DiscordServerId{}), do: false
end
