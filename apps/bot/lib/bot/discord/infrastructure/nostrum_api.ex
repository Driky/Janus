defmodule Bot.Discord.Infrastructure.NostrumApi do
  @moduledoc """
  `Bot.Discord.Infrastructure.DiscordApi` through Nostrum's REST client.
  """

  @behaviour Bot.Discord.Infrastructure.DiscordApi

  alias Nostrum.Api.ApplicationCommand
  alias Nostrum.Api.Interaction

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
