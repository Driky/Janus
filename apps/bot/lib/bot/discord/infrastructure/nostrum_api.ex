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
      {:ok} -> {:error, :empty_response}
      {:error, _reason} = error -> error
    end
  end

  # Nostrum.Api.Channel.get/1 decodes into Nostrum's channel struct, which
  # has no flags field and drops them; this decodes the answer as it is.
  @impl true
  def fetch_channel(channel_id) do
    case Nostrum.Api.request(:get, "/channels/#{channel_id}") do
      {:ok, body} when is_binary(body) -> JSON.decode(body)
      {:ok} -> {:error, :empty_response}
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
      {:ok} -> {:ok}
      {:ok, _body} -> {:ok}
      {:error, _reason} = error -> error
    end
  end

  @impl true
  def bot_user_id do
    case Me.get() do
      %User{id: id} -> id
      nil -> nil
    end
  end

  @impl true
  def modify_channel(channel_id, changes), do: Channel.modify(channel_id, changes)

  @impl true
  def cached_guild(guild_id), do: GuildCache.get(guild_id)

  @impl true
  def fetch_guild(guild_id), do: Guild.get(guild_id)

  @impl true
  def bulk_overwrite_guild_commands(application_id, guild_id, commands),
    do: ApplicationCommand.bulk_overwrite_guild_commands(application_id, guild_id, commands)

  @impl true
  def bulk_overwrite_global_commands(application_id, commands),
    do: ApplicationCommand.bulk_overwrite_global_commands(application_id, commands)

  @impl true
  def create_interaction_response(interaction, response),
    do: Interaction.create_response(interaction, response)

  @impl true
  def edit_interaction_response(interaction, response),
    do: Interaction.edit_response(interaction, response)
end
