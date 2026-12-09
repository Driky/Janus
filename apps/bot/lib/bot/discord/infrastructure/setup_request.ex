defmodule Bot.Discord.Infrastructure.SetupRequest do
  @moduledoc """
  Translates a `/setup` interaction from Nostrum into the request of
  `Bot.Discord.Application.SetUpForum`: the acting member, already
  translated, and the channel the member picked in the `forum` option, with
  its type as Discord resolved it, so no Discord type crosses inward.
  """

  alias Bot.Discord.Application.SetUpForum
  alias Bot.Discord.Domain.DiscordMember
  alias Nostrum.Struct.ApplicationCommandInteractionData
  alias Nostrum.Struct.ApplicationCommandInteractionDataOption
  alias Nostrum.Struct.Interaction

  @doc "The setup request a `/setup` interaction by `member` makes."
  @spec request(Interaction.t(), DiscordMember.t()) :: SetUpForum.request()
  def request(
        %Interaction{
          data: %ApplicationCommandInteractionData{
            options: [
              %ApplicationCommandInteractionDataOption{name: "forum", value: channel_id}
            ],
            resolved: %{channels: channels}
          }
        },
        %DiscordMember{} = member
      ) do
    %{
      member: member,
      channel_id: Integer.to_string(channel_id),
      channel_type: Map.fetch!(channels, channel_id).type
    }
  end
end
