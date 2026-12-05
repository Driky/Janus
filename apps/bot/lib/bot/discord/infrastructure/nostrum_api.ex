defmodule Bot.Discord.Infrastructure.NostrumApi do
  @moduledoc """
  `Bot.Discord.Infrastructure.DiscordApi` through Nostrum's REST client.
  """

  @behaviour Bot.Discord.Infrastructure.DiscordApi

  alias Nostrum.Api.ApplicationCommand
  alias Nostrum.Api.Guild
  alias Nostrum.Api.Interaction
  alias Nostrum.Cache.GuildCache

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
