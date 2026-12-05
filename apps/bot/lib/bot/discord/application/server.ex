defmodule Bot.Discord.Application.Server do
  @moduledoc """
  The port through which the use cases reach the server. The infrastructure
  layer implements it over HTTP, through the generated client.
  """

  alias Bot.Discord.Domain.DiscordMember
  alias Bot.Discord.Domain.ForumSetup

  @typedoc """
  A role a member holds in the Discord server they act in, as the server's
  role check decides it: `:server_admin` when they hold admin rights there.
  """
  @type role :: :server_admin

  @typedoc """
  The Person behind a Discord member: their ID on the server, whether this
  call registered them, and the roles they hold in the Discord server they
  act in, none outside any server. Only the roles this bot knows are
  listed: one the server added later is left out. A handler that gates on a role checks
  for it in `roles`, such as `:server_admin in person.roles`.
  """
  @type resolved_person :: %{person_id: String.t(), created?: boolean(), roles: [role()]}

  @doc """
  Pings the server. Returns the message it answered, or an error whose
  reason the implementation has already logged.
  """
  @callback ping() :: {:ok, message :: String.t()} | {:error, reason :: term()}

  @doc """
  Resolves the Person behind a Discord member, whom the server registers on
  first sight, sending the Discord server they act in and whether they
  hold admin rights there. Returns the Person with their roles, or an error
  whose reason the implementation has already logged.
  """
  @callback resolve_person(DiscordMember.t()) ::
              {:ok, resolved_person()} | {:error, reason :: term()}

  @doc """
  Saves `forum_id`, a decimal string, as the forum channel of the Discord
  server `member` acts in, replacing the one it had, sending the member
  who picked it, as `c:resolve_person/1` does, since the server saves it
  only for a server admin there. Returns `:ok`, or an error whose coarse
  reason (`t:Bot.Discord.Domain.ForumSetup.server_failure/0`) says what
  may fix it, the implementation having already logged the whole cause.
  Unlike the other calls, its reason is coarse, since the setup's reply
  tells an admin what to do from it.
  """
  @callback set_forum_channel(DiscordMember.t(), forum_id :: String.t()) ::
              :ok | {:error, ForumSetup.server_failure()}
end
