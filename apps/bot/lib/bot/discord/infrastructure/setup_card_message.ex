defmodule Bot.Discord.Infrastructure.SetupCardMessage do
  @moduledoc """
  The setup card (`Bot.Discord.Domain.SetupCard`) as the edit of a private
  reply: an embed, whose description and field values Discord renders
  timestamp markup in, and the card's buttons in one action row
  (`Bot.Discord.Infrastructure.ButtonRow`). An embed takes a description
  of 4,096 characters, room for an event's 4,000, where a message's
  content takes 2,000.
  """

  alias Bot.Discord.Domain.SetupCard
  alias Bot.Discord.Infrastructure.ButtonRow

  @doc "The edit that shows `card`, replacing whatever the reply held."
  @spec edit(SetupCard.t()) :: map()
  def edit(card) do
    %{
      content: "",
      embeds: [
        %{
          title: card.title,
          description: card.description,
          fields: Enum.map(card.fields, &%{name: &1.name, value: &1.value}),
          footer: %{text: card.footer}
        }
      ],
      components: ButtonRow.components(card.controls)
    }
  end
end
