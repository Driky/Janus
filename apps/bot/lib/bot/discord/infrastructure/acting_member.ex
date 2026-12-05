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

  @spec from_interaction(Interaction.t()) :: DiscordMember.t()
  def from_interaction(%Interaction{user: %User{} = user}),
    do: %DiscordMember{user_id: Integer.to_string(user.id), display_name: user.global_name}
end
