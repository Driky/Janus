defmodule Bot.Discord.Infrastructure.ButtonRow do
  @moduledoc """
  Buttons as Discord components: each control a secondary-style button
  carrying its encoded button ID, all of them in one action row. The
  setup card, the mode choice and the private replies that offer a way on
  render their buttons through it.
  """

  alias Bot.Discord.Domain.ButtonId

  # A secondary-style button (component type 2, style 2) in an action row
  # (component type 1).
  @action_row 1
  @button 2
  @secondary 2

  @doc """
  The buttons `controls`, as plain data with their button IDs, in one
  action row, for a message's components.
  """
  @spec components([%{label: String.t(), button_id: ButtonId.t()}, ...]) :: [map(), ...]
  def components(controls), do: [%{type: @action_row, components: Enum.map(controls, &button/1)}]

  defp button(%{label: label, button_id: button_id}),
    do: %{type: @button, style: @secondary, label: label, custom_id: ButtonId.encode(button_id)}
end
