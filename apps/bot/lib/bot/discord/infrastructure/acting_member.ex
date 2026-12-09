defmodule Bot.Discord.Infrastructure.ActingMember do
  @moduledoc """
  Translates the user acting in a Nostrum interaction into a
  `Bot.Discord.Domain.DiscordMember`.

  Discord sends the user under `member` in a guild and on its own in a DM;
  Nostrum 0.10.4 copies the guild one to the interaction's `user` too (its
  `Guild.Member` keeps only the user's ID), so `user` holds it either way.

  In a guild, the member acts in that Discord server, and it reads whether
  they hold admin rights there, read again on every interaction so a
  revoked right counts at once: the Administrator permission, which the
  guild's owner always holds. It works them out from the member's roles in
  the interaction and the guild's roles and owner, from Nostrum's guild
  cache or, when the cache misses it, Discord's REST API, both through
  `Bot.Discord.Infrastructure.DiscordApi`. The REST fetch runs under
  `Bot.Discord.Infrastructure.GuildFetchSupervisor` and gets the time in
  the `:bot` application's `:guild_fetch_timeout_ms` (2 seconds), after
  which it counts as failed, though Nostrum still sends the request it
  queued. A fetch that raises, exits, throws or is killed counts as
  failed too. When neither gives the guild, or the interaction carries no
  member, the member counts as no Discord server admin, a warning names
  the guild and the user by ID, and their Person is resolved all the
  same. In a DM there is no Discord server and no admin rights.
  """

  require Logger

  alias Bot.Discord.Domain.DiscordMember
  alias Bot.Discord.Infrastructure.GuildFetchSupervisor
  alias Nostrum.Struct.Guild.Member
  alias Nostrum.Struct.Interaction
  alias Nostrum.Struct.User

  @doc """
  The acting member: their user ID as a decimal string, and their global
  display name on Discord, or their username when they set none or one
  that is only whitespace. A guild nickname is left out: it belongs to one
  guild, the Person to all.
  """
  @spec from_interaction(Interaction.t()) :: DiscordMember.t()
  def from_interaction(%Interaction{user: %User{} = user} = interaction) do
    %DiscordMember{
      user_id: Integer.to_string(user.id),
      display_name: display_name(user),
      server_id: server_id(interaction.guild_id),
      discord_server_admin?: discord_server_admin?(interaction)
    }
  end

  @doc """
  Who acts and in which Discord server, as decimal strings, the Discord
  server nil in a direct message, without their display name or admin
  rights: a read that touches neither Nostrum's guild cache nor Discord,
  for an acknowledgement that must leave within Discord's 3 seconds, such
  as a form prefilled with the member's time zone.
  """
  @spec ids(Interaction.t()) :: %{user_id: String.t(), server_id: String.t() | nil}
  def ids(%Interaction{user: %User{id: user_id}, guild_id: guild_id}),
    do: %{user_id: Integer.to_string(user_id), server_id: server_id(guild_id)}

  # Discord sends no guild ID for an interaction in a DM.
  @doc """
  Who acts and in which Discord server, as `ids/1` reads them, for the
  line that logs how the interaction ended, which must be written
  whatever the interaction holds: an ID that is not where Nostrum puts it
  is `:unknown`, rather than a crash.
  """
  @spec logged_ids(Interaction.t()) :: %{
          user_id: String.t() | :unknown,
          server_id: String.t() | nil | :unknown
        }
  def logged_ids(%Interaction{} = interaction),
    do: %{user_id: logged_user_id(interaction.user), server_id: logged_server_id(interaction)}

  defp logged_user_id(%User{id: user_id}) when is_integer(user_id),
    do: Integer.to_string(user_id)

  defp logged_user_id(_user), do: :unknown

  defp logged_server_id(%Interaction{guild_id: guild_id})
       when is_nil(guild_id) or is_integer(guild_id),
       do: server_id(guild_id)

  defp logged_server_id(_interaction), do: :unknown

  defp server_id(nil), do: nil
  defp server_id(guild_id), do: Integer.to_string(guild_id)

  # Nostrum 0.10.4 drops the permissions Discord sends with the
  # interaction's member, so they are worked out again from the member's
  # roles, which the interaction carries, and the guild's roles and owner.
  # Member.guild_permissions/2 counts the owner and the @everyone role, and
  # gives every permission to Administrator. Channel overwrites cannot
  # grant or take Administrator, so the guild's permissions are the answer.
  defp discord_server_admin?(%Interaction{guild_id: nil}), do: false

  # Not knowing the rights never grants them: the member counts as no
  # Discord server admin, and their Person is resolved all the same.
  defp discord_server_admin?(%Interaction{guild_id: guild_id, member: %Member{} = member}) do
    case guild(guild_id) do
      {:ok, guild} ->
        :administrator in Member.guild_permissions(member, guild)

      {:error, :fetch_timeout} ->
        no_admin_rights(
          member.user_id,
          guild_id,
          "the guild cache does not hold the guild and fetching it did not answer " <>
            "within #{guild_fetch_timeout_ms()} ms"
        )

      {:error, {:crashed, kind, tag}} ->
        no_admin_rights(
          member.user_id,
          guild_id,
          "the guild cache does not hold the guild and fetching it crashed (#{kind} #{tag})"
        )

      {:error, reason} ->
        no_admin_rights(
          member.user_id,
          guild_id,
          "the guild cache does not hold the guild and fetching it failed (#{inspect(reason)})"
        )
    end
  end

  # Discord sends the member with every guild interaction, but Nostrum's
  # interaction makes it optional: without it, the roles are unknown.
  defp discord_server_admin?(%Interaction{guild_id: guild_id, user: %User{id: user_id}}),
    do: no_admin_rights(user_id, guild_id, "the interaction carries no member")

  # The line names the guild and the user by ID, never the member's names.
  defp no_admin_rights(user_id, guild_id, cause) do
    Logger.warning(
      "Could not read the admin rights of Discord user #{user_id} in guild #{guild_id}, " <>
        "so they count as no Discord server admin: #{cause}."
    )

    false
  end

  # The cache answers without a request; it misses a guild whose
  # GUILD_CREATE has not come in yet, and Discord's REST API answers then.
  defp guild(guild_id) do
    case discord_api().cached_guild(guild_id) do
      {:ok, guild} -> {:ok, guild}
      {:error, :not_found} -> fetch_guild(guild_id)
    end
  end

  # Nostrum queues the request behind Discord's rate limits and waits for
  # it with no time limit, so it runs in a task given up after the
  # configured time. Giving up stops only the wait: the request stays
  # queued in Nostrum's ratelimiter and is still sent, so a timeout does
  # not lighten the load on that bucket. Whatever the fetch raises, exits
  # or throws is a failed fetch like any other, named by its kind and its
  # tag only (see crash_tag/1). The task is not linked to this process, so
  # a task killed from outside is one more failed fetch, not a crash here.
  # Should this process die first, the task ends on its own once Nostrum
  # answers.
  defp fetch_guild(guild_id) do
    discord_api = discord_api()

    task =
      Task.Supervisor.async_nolink(GuildFetchSupervisor, fn ->
        caught(fn -> discord_api.fetch_guild(guild_id) end)
      end)

    case Task.yield(task, guild_fetch_timeout_ms()) || Task.shutdown(task, :brutal_kill) do
      {:ok, {:returned, result}} -> result
      {:ok, {:raised, kind, reason}} -> {:error, {:crashed, kind, crash_tag(reason)}}
      {:exit, reason} -> {:error, {:crashed, :exit, crash_tag(reason)}}
      nil -> {:error, :fetch_timeout}
    end
  end

  defp caught(fun) do
    {:returned, fun.()}
  catch
    kind, reason -> {:raised, kind, reason}
  end

  # An exception's message, or the rest of an exit reason or a thrown
  # value, can carry the member's names, so the log gets the exception's
  # module, or the atom a reason is or starts with, and nothing else.
  defp crash_tag(%module{__exception__: true}), do: inspect(module)
  defp crash_tag(reason) when is_atom(reason), do: inspect(reason)

  defp crash_tag(reason) when is_tuple(reason) and is_atom(elem(reason, 0)),
    do: inspect(elem(reason, 0))

  defp crash_tag(_reason), do: "a reason it does not log"

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)

  defp guild_fetch_timeout_ms, do: Application.fetch_env!(:bot, :guild_fetch_timeout_ms)

  # A global name that is only whitespace (String.trim/1 trims Unicode
  # whitespace, as the server does) would be refused as blank, so it counts
  # as none.
  defp display_name(%User{global_name: nil, username: username}), do: username

  defp display_name(%User{global_name: global_name, username: username}) do
    if String.trim(global_name) == "", do: username, else: global_name
  end
end
