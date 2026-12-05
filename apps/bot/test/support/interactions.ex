defmodule Bot.Test.Interactions do
  @moduledoc """
  Interactions as Nostrum hands them to consumers, for the tests that feed
  the consumer or the button router a click.
  """

  # Test code, outside the bot's layers, as the server's test support is.
  use Boundary, top_level?: true, check: [in: false, out: false]

  import ExUnit.Assertions
  import ExUnit.CaptureLog

  alias Nostrum.Struct.ApplicationCommandInteractionData
  alias Nostrum.Struct.Interaction
  alias Nostrum.Struct.User

  # Discord's interaction type for a click on a message component, and the
  # component type of a button.
  @message_component 3
  @button 2

  # The start of the line the button router logs when a handler crashes.
  @handler_crash "The handler of the button interaction"

  @doc """
  A click on a button whose custom ID is `custom_id`: a message component
  interaction (type 3) on a button (component type 2), by the member Ada. The custom ID is all
  the click says about the button, as after a restart.
  """
  def button_interaction(custom_id) do
    %Interaction{
      id: 1_300_000_000_000_000_002,
      application_id: 1_200_000_000_000_000_001,
      type: @message_component,
      token: "button-interaction-token",
      guild_id: 1_100_000_000_000_000_001,
      data: %ApplicationCommandInteractionData{custom_id: custom_id, component_type: @button},
      user: %User{id: 80_351_110_224_678_912, username: "ada", global_name: "Ada"}
    }
  end

  @doc """
  Runs `click`, which hands a button click to the consumer or the button
  router, and returns what it logged, failing if a button handler crashed.
  The router catches whatever a handler raises, a mock's unexpected call or
  unmatched arguments included, so a mistake made inside a handler would
  otherwise pass unseen. A mock reached through a handler therefore sends
  what it gets to the test process, which asserts on it there.
  """
  def capture_click_log(click) do
    log = capture_log(click)
    refute log =~ @handler_crash, "A button handler crashed:\n#{log}"
    log
  end
end
