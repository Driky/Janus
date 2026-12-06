defmodule Bot.Discord.Infrastructure.SetupCardMessage do
  @moduledoc """
  The setup card (`Bot.Discord.Domain.SetupCard`) as the edit of a private
  reply: an embed, whose description and field values Discord renders
  timestamp markup in, and the card's buttons in one action row. An embed
  takes a description of 4,096 characters, room for an event's 4,000,
  where a message's content takes 2,000.
  """

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.SetupCard

  # A secondary-style button (component type 2, style 2) in an action row
  # (component type 1).
  @action_row 1
  @button 2
  @secondary 2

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
      components: [%{type: @action_row, components: Enum.map(card.controls, &button/1)}]
    }
  end

  @doc """
  The buttons `controls`, as plain data with their button IDs, in one
  action row, for a reply's components.
  """
  @spec components([%{label: String.t(), button_id: ButtonId.t()}, ...]) :: [map(), ...]
  def components(controls), do: [%{type: @action_row, components: Enum.map(controls, &button/1)}]

  defp button(%{label: label, button_id: button_id}),
    do: %{type: @button, style: @secondary, label: label, custom_id: ButtonId.encode(button_id)}
end
