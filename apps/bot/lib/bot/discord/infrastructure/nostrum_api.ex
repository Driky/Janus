defmodule Bot.Discord.Infrastructure.NostrumApi do
  @moduledoc """
  `Bot.Discord.Infrastructure.DiscordApi` through Nostrum's REST client,
  and Nostrum's cache for the bot's own user.
  """

  @behaviour Bot.Discord.Infrastructure.DiscordApi

  alias Nostrum.Api.ApplicationCommand
  alias Nostrum.Api.Channel
  alias Nostrum.Api.Guild
  alias Nostrum.Api.Interaction
  alias Nostrum.Api.Message
  alias Nostrum.Api.Thread
  alias Nostrum.Cache.GuildCache
  alias Nostrum.Cache.Me
  alias Nostrum.Struct.User

  # Nostrum.Api.Self.application_information/0 asks /oauth2/applications/@me
  # and decodes the keys into atoms, made from whatever Discord sends. This
  # asks /applications/@me, whose answer also holds the flags, the install
  # link and the team, and decodes it with string keys.
  @impl true
  def fetch_application do
    case Nostrum.Api.request(:get, "/applications/@me") do
      {:ok, body} when is_binary(body) -> JSON.decode(body)
      :ok -> {:error, :empty_response}
      {:error, _reason} = error -> error
    end
  end

  # Nostrum.Api.Channel.get/1 decodes into Nostrum's channel struct, which
  # has no flags field and drops them; this decodes the answer as it is.
  @impl true
  def fetch_channel(channel_id) do
    case Nostrum.Api.request(:get, "/channels/#{channel_id}") do
      {:ok, body} when is_binary(body) -> JSON.decode(body)
      :ok -> {:error, :empty_response}
      {:error, _reason} = error -> error
    end
  end

  # Nostrum.Api.Channel.edit_permissions/4 is specced for API v6's string
  # type ("role" or "member") and integer bits; v10 takes the type as 0 or 1
  # and the bits as strings, so the request is sent as it is.
  @impl true
  def edit_channel_permissions(channel_id, overwrite_id, permission_info) do
    case Nostrum.Api.request(
           :put,
           "/channels/#{channel_id}/permissions/#{overwrite_id}",
           permission_info
         ) do
      :ok -> {:ok}
      {:ok, _body} -> {:ok}
      {:error, _reason} = error -> error
    end
  end

  # Nostrum.Api.Thread.list/1 and public_archived_threads/2 decode into
  # Nostrum's channel struct, which has no flags or applied_tags fields and
  # drops them; these decode the answers as they are.
  @impl true
  def list_active_guild_threads(guild_id),
    do: decoded(Nostrum.Api.request(:get, "/guilds/#{guild_id}/threads/active"))

  @impl true
  def list_public_archived_threads(channel_id, before) do
    params = if before, do: [limit: 100, before: before], else: [limit: 100]

    :get
    |> Nostrum.Api.request("/channels/#{channel_id}/threads/archived/public", "", params)
    |> decoded()
  end

  # Nostrum.Api.Thread.create_in_forum/3 decodes into Nostrum's channel
  # struct too; the post's ID is all that is read, but the answer is kept as
  # Discord sends it, like the listings.
  @impl true
  def create_forum_thread(forum_id, thread),
    do: decoded(Nostrum.Api.request(:post, "/channels/#{forum_id}/threads", thread))

  @impl true
  def edit_message(channel_id, message_id, changes),
    do: port_answer(Message.edit(channel_id, message_id, changes))

  @impl true
  def get_thread_member(thread_id, user_id), do: port_answer(Thread.member(thread_id, user_id))

  @impl true
  def fetch_message(channel_id, message_id), do: port_answer(Message.get(channel_id, message_id))

  @impl true
  def create_message(channel_id, message), do: port_answer(Message.create(channel_id, message))

  @impl true
  def create_dm(user_id), do: port_answer(Nostrum.Api.User.create_dm(user_id))

  # Nostrum pages a limit over 100 itself; one page is asked for at a time,
  # so the caller bounds how many it reads.
  @impl true
  def list_messages_after(channel_id, after_id, limit) when limit <= 100,
    do: port_answer(Channel.messages(channel_id, limit, {:after, after_id}))

  @impl true
  def delete_message(channel_id, message_id),
    do: port_answer(Message.delete(channel_id, message_id))

  @impl true
  def delete_channel(channel_id), do: port_answer(Channel.delete(channel_id))

  defp decoded({:ok, body}) when is_binary(body), do: JSON.decode(body)
  defp decoded(:ok), do: {:error, :empty_response}
  defp decoded({:error, _reason} = error), do: error

  @impl true
  def bot_user_id do
    case Me.get() do
      %User{id: id} -> id
      nil -> nil
    end
  end

  @impl true
  def modify_channel(channel_id, changes), do: port_answer(Channel.modify(channel_id, changes))

  @impl true
  def cached_guild(guild_id), do: GuildCache.get(guild_id)

  @impl true
  def fetch_guild(guild_id), do: port_answer(Guild.get(guild_id))

  @impl true
  def bulk_overwrite_guild_commands(application_id, guild_id, commands),
    do:
      port_answer(
        ApplicationCommand.bulk_overwrite_guild_commands(application_id, guild_id, commands)
      )

  @impl true
  def bulk_overwrite_global_commands(application_id, commands),
    do: port_answer(ApplicationCommand.bulk_overwrite_global_commands(application_id, commands))

  @impl true
  def create_interaction_response(interaction, response),
    do: port_answer(Interaction.create_response(interaction, response))

  @impl true
  def edit_interaction_response(interaction, response),
    do: port_answer(Interaction.edit_response(interaction, response))

  @impl true
  def create_followup_message(interaction, message),
    do:
      port_answer(
        Interaction.create_followup_message(
          interaction.application_id,
          interaction.token,
          message
        )
      )

  @doc """
  What Nostrum answered a REST call with, as the Discord API port
  describes it: Nostrum 0.11 answers a call Discord answered with no body
  (an interaction response created, a message or a channel deleted) with
  `:ok`, where 0.10 answered `{:ok}`, the shape the port describes and
  every caller matches. Every other answer is left as it is.
  """
  @spec port_answer(:ok | {:ok, body} | {:error, reason}) ::
          {:ok} | {:ok, body} | {:error, reason}
        when body: term(), reason: term()
  def port_answer(:ok), do: {:ok}
  def port_answer(answer), do: answer
end
