defmodule Bot.Discord.Infrastructure.ActingMember do
  @moduledoc """
  Translates the user acting in a Nostrum interaction into a
  `Bot.Discord.Domain.DiscordMember`.

  Discord sends the user under `member` in a guild and on its own in a DM;
  Nostrum 0.10.4 copies the guild one to the interaction's `user` too (its
  `Guild.Member` keeps only the user's ID), so `user` holds it either way.
  """

  alias Bot.Discord.Domain.DiscordMember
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
      server_id: server_id(interaction.guild_id)
    }
  end

  # Discord sends no guild ID for an interaction in a DM.
  defp server_id(nil), do: nil
  defp server_id(guild_id), do: Integer.to_string(guild_id)

  # A global name that is only whitespace (String.trim/1 trims Unicode
  # whitespace, as the server does) would be refused as blank, so it counts
  # as none.
  defp display_name(%User{global_name: nil, username: username}), do: username

  defp display_name(%User{global_name: global_name, username: username}) do
    if String.trim(global_name) == "", do: username, else: global_name
  end
end
