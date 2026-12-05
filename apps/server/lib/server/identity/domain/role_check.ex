defmodule Server.Identity.Domain.RoleCheck do
  @moduledoc """
  The role checks of the Identity and Access context: which roles an actor
  holds. Every other context asks them, through `Server.Identity`, instead
  of reading Discord's rights itself.
  """

  alias Server.Identity.Domain.Actor
  alias Server.Identity.Domain.DiscordServerId

  @doc "Whether `actor` is server admin of the Discord server `discord_server_id`."
  @spec server_admin?(Actor.t(), DiscordServerId.t()) :: boolean()
  def server_admin?(
        %Actor{discord_server_id: discord_server_id, administrator?: administrator?},
        %DiscordServerId{} = discord_server_id
      ),
      do: administrator?

  def server_admin?(%Actor{}, %DiscordServerId{}), do: false
end
