defmodule Bot.Discord.Infrastructure.SetupCommand do
  @moduledoc """
  Translates a `/setup` interaction from Nostrum into the request of
  `Bot.Discord.Application.SetUpForum`: the guild, and the channel the
  admin picked in the `forum` option, with its type as Discord resolved
  it, so no Discord type crosses inward.
  """

  alias Bot.Discord.Application.SetUpForum
  alias Nostrum.Struct.ApplicationCommandInteractionData
  alias Nostrum.Struct.ApplicationCommandInteractionDataOption
  alias Nostrum.Struct.Interaction

  @doc "The setup request a `/setup` interaction makes."
  @spec request(Interaction.t()) :: SetUpForum.request()
  def request(%Interaction{
        guild_id: guild_id,
        data: %ApplicationCommandInteractionData{
          options: [%ApplicationCommandInteractionDataOption{name: "forum", value: channel_id}],
          resolved: %{channels: channels}
        }
      }) do
    %{
      guild_id: Integer.to_string(guild_id),
      channel_id: Integer.to_string(channel_id),
      channel_type: Map.fetch!(channels, channel_id).type
    }
  end
end
