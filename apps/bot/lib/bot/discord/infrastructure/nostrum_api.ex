defmodule Bot.Discord.Infrastructure.NostrumApi do
  @moduledoc """
  `Bot.Discord.Infrastructure.DiscordApi` through Nostrum's REST client.
  """

  @behaviour Bot.Discord.Infrastructure.DiscordApi

  alias Nostrum.Api.ApplicationCommand
  alias Nostrum.Api.Channel
  alias Nostrum.Api.Interaction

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

  @impl true
  def edit_channel_permissions(channel_id, overwrite_id, permission_info),
    do: Channel.edit_permissions(channel_id, overwrite_id, permission_info)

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
