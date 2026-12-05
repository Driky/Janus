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
  display name on Discord, or their username when they set none. A guild
  nickname is left out: it belongs to one guild, the Person to all.
  """
  @spec from_interaction(Interaction.t()) :: DiscordMember.t()
  def from_interaction(%Interaction{user: %User{} = user}),
    do: %DiscordMember{user_id: Integer.to_string(user.id), display_name: display_name(user)}

  defp display_name(%User{global_name: nil, username: username}), do: username
  defp display_name(%User{global_name: global_name}), do: global_name
end
