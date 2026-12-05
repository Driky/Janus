defmodule Bot.Test.Interactions do
  @moduledoc """
  Interactions as Nostrum hands them to consumers, for the tests that feed
  the consumer or the button router a click.
  """

  # Test code, outside the bot's layers, as the server's test support is.
  use Boundary, top_level?: true, check: [in: false, out: false]

  alias Nostrum.Struct.ApplicationCommandInteractionData
  alias Nostrum.Struct.Interaction

  # Discord's interaction type for a click on a message component, and the
  # component type of a button.
  @message_component 3
  @button 2

  @doc """
  A click on a button whose custom ID is `custom_id`: a message component
  interaction (type 3) on a button (component type 2). The custom ID is all
  the click says about the button, as after a restart.
  """
  def button_interaction(custom_id) do
    %Interaction{
      id: 1_300_000_000_000_000_002,
      application_id: 1_200_000_000_000_000_001,
      type: @message_component,
      token: "button-interaction-token",
      guild_id: 1_100_000_000_000_000_001,
      data: %ApplicationCommandInteractionData{custom_id: custom_id, component_type: @button}
    }
  end
end
