defmodule Bot.Discord.Application.ResolveActingPerson do
  @moduledoc """
  The use case every interaction starts with: resolves the Person behind the
  Discord member who acts, so what they do belongs to their Person, not to
  their Discord ID. The server registers the Person on the member's first
  interaction.
  """

  alias Bot.Discord.Application.Server
  alias Bot.Discord.Domain.DiscordMember

  @doc """
  Resolves `member`'s Person through `server`, an implementation of
  `Bot.Discord.Application.Server`.
  """
  @spec run(module(), DiscordMember.t()) ::
          {:ok, Server.resolved_person()} | {:error, reason :: term()}
  def run(server, %DiscordMember{} = member), do: server.resolve_person(member)
end
