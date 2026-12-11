defmodule Bot.Discord.Infrastructure.ButtonRow do
  @moduledoc """
  Buttons as Discord components: each control a secondary-style button
  carrying its encoded button ID, or a danger-style one for a control
  whose effect is public and cannot be undone (`style: :danger`), all of
  them in one action row. The setup card, the Overview tab, the mode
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

  @doc """
  The buttons `controls`, as plain data with their button IDs, in one
  action row, for a message's components; no component at all for no
  control, since Discord refuses an action row with no button in it.
  """
  @spec components([control()]) :: [map()]
  def components([]), do: []
  def components(controls), do: [%{type: @action_row, components: Enum.map(controls, &button/1)}]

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
