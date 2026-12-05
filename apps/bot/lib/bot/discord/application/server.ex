defmodule Bot.Discord.Application.Server do
  @moduledoc """
  The port through which the use cases reach the server. The infrastructure
  layer implements it over HTTP, through the generated client.
  """

  alias Bot.Discord.Domain.DiscordMember
  alias Bot.Discord.Domain.ForumSetup

  @typedoc """
  The Person behind a Discord member: their ID on the server, and whether
  this call registered them.
  """
  @type resolved_person :: %{person_id: String.t(), created?: boolean()}

  @doc """
  Pings the server. Returns the message it answered, or an error whose
  reason the implementation has already logged.
  """
  @callback ping() :: {:ok, message :: String.t()} | {:error, reason :: term()}

  @doc """
  Resolves the Person behind a Discord member, whom the server registers on
  first sight. Returns the Person, or an error whose reason the
  implementation has already logged.
  """
  @callback resolve_person(DiscordMember.t()) ::
              {:ok, resolved_person()} | {:error, reason :: term()}

  @doc """
  Saves the forum channel of a Discord server, both IDs as decimal strings,
  replacing the one it had. Returns `:ok`, or an error whose coarse reason
  (`t:Bot.Discord.Domain.ForumSetup.server_failure/0`) says what may fix
  it, the implementation having already logged the whole cause. Unlike
  the other calls, its reason is coarse, since the setup's reply tells an
  admin what to do from it.
  """
  @callback set_forum_channel(guild_id :: String.t(), forum_id :: String.t()) ::
              :ok | {:error, ForumSetup.server_failure()}
end
