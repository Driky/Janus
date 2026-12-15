defmodule Bot.Discord.Infrastructure.ButtonRow do
  @moduledoc """
  Buttons as Discord components: each control a secondary-style button
  carrying its encoded button ID, or a danger-style one for a control
  whose effect is public and cannot be undone (`style: :danger`), in
  action rows of five at most, the most Discord takes in one. The setup card, the Overview tab, the mode
  choice and the private replies that offer a way on render their buttons
  through it.
  """

  alias Bot.Discord.Domain.ButtonId

  # A secondary-style button (component type 2, style 2) in an action row
  # (component type 1).
  @action_row 1
  @button 2
  @secondary 2
  @danger 4

  # The most buttons Discord takes in one action row.
  @row_size 5

  @doc """
  The buttons `controls`, as plain data with their button IDs, in order,
  for a message's components: a new action row starts after every fifth,
  and no control gives no component at all, since Discord refuses an
  action row with no button in it.
  """
  @spec components([control()]) :: [map()]
  def components(controls) do
    for row <- Enum.chunk_every(controls, @row_size),
        do: %{type: @action_row, components: Enum.map(row, &button/1)}
  end

  @typedoc "A button to draw: its label, its button ID, and its style, secondary unless given."
  @type control :: %{
          required(:label) => String.t(),
          required(:button_id) => ButtonId.t(),
          optional(:style) => :danger
        }

  defp button(%{label: label, button_id: button_id} = control),
    do: %{
      type: @button,
      style: style(control),
      label: label,
      custom_id: ButtonId.encode(button_id)
    }

  defp style(%{style: :danger}), do: @danger
  defp style(_control), do: @secondary
end
