defmodule Bot.Discord.Infrastructure.ButtonRouterTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog
  import Mox

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Infrastructure.ButtonRouter
  alias Nostrum.Error.ApiError
  alias Nostrum.Struct.ApplicationCommandInteractionData
  alias Nostrum.Struct.Interaction

  # Handlers the router calls in the test process: one reports the click
  # back to the test, the other fails the test if the router picks it.
  defmodule RecordingHandler do
    @moduledoc false
    @behaviour Bot.Discord.Infrastructure.ButtonHandler

    @impl true
    def handle(interaction, button_id) do
      send(self(), {:handled, interaction, button_id})
      :ok
    end
  end

  defmodule UnexpectedHandler do
    @moduledoc false
    @behaviour Bot.Discord.Infrastructure.ButtonHandler

    @impl true
    def handle(_interaction, _button_id), do: raise("the click went to the wrong handler")
  end

  setup :verify_on_exit!

  # Nothing but the custom ID on the message decides the route, so a button
  # posted before a restart reaches the same handler after it.
  test "routes a click to its action's handler, with the event ID from the custom ID" do
    event_id = "0193f1a2-7b3c-7def-8123-456789abcdef"
    custom_id = "interested:0193f1a2-7b3c-7def-8123-456789abcdef"
    routes = %{"interested" => RecordingHandler, "ping" => UnexpectedHandler}
    expected_button_id = %ButtonId{action: "interested", event_id: event_id}
    interaction = button_interaction(custom_id)

    ButtonRouter.route(interaction, routes)

    assert_received {:handled, ^interaction, ^expected_button_id}
  end

  # A button whose action was retired, or a custom ID the bot never made.
  # Discord shows "This interaction failed" for a click left unanswered for
  # 3 seconds, so the member who clicked is told, privately, instead.
  for {label, custom_id} <- [
        {"an action with no route", "rsvp"},
        {"an action that is not lowercase snake case", "Ping"},
        {"an event ID that is not a UUID", "interested:42"},
        {"a third segment", "interested:0193f1a2-7b3c-7def-8123-456789abcdef:extra"}
      ] do
    @tag :capture_log
    test "answers privately that the button no longer works: #{label}" do
      custom_id = unquote(custom_id)
      routes = %{"interested" => UnexpectedHandler, "ping" => UnexpectedHandler}
      interaction = button_interaction(custom_id)

      expected_response = %{
        type: 4,
        data: %{content: "This button no longer works.", flags: 64}
      }

      expect(Bot.DiscordApiMock, :create_interaction_response, fn
        ^interaction, ^expected_response -> {:ok}
      end)

      ButtonRouter.route(interaction, routes)
    end
  end

  test "logs a warning naming the interaction and the custom ID of an unknown button" do
    custom_id = "rsvp"
    routes = %{"ping" => UnexpectedHandler}
    interaction = button_interaction(custom_id)

    expected_line =
      "[warning] The button interaction 1300000000000000002 has no route, so it is " <>
        ~s(answered that the button no longer works: custom ID "rsvp" \(unknown_action\).\n)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)

    log = capture_log(fn -> ButtonRouter.route(interaction, routes) end)

    assert log =~ expected_line
  end

  # Discord caps a custom ID at 100 characters, but the bot does not take the
  # gateway's word for it: a longer one must not flood the log.
  test "logs at most the first 100 characters of an overlong custom ID" do
    custom_id = String.duplicate("a", 1_000)
    routes = %{"ping" => UnexpectedHandler}
    interaction = button_interaction(custom_id)
    logged_part = String.duplicate("a", 100)
    expected_fragment = ~s(custom ID "#{logged_part}" <> ... \(malformed\).\n)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)

    log = capture_log(fn -> ButtonRouter.route(interaction, routes) end)

    assert log =~ expected_fragment
  end

  # Discord refuses an answer that comes too late (10062 Unknown
  # interaction). The warning about the click is logged before the answer
  # is sent, so it says the answer is being given, not that it was.
  test "logs a refused answer to an unknown button" do
    custom_id = "rsvp"
    routes = %{"ping" => UnexpectedHandler}
    interaction = button_interaction(custom_id)

    refusal = %ApiError{
      status_code: 404,
      response: %{code: 10_062, message: "Unknown interaction"}
    }

    expected_line =
      "[error] Could not answer the button interaction 1300000000000000002 that the " <>
        "button no longer works: "

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ ->
      {:error, refusal}
    end)

    log = capture_log(fn -> ButtonRouter.route(interaction, routes) end)

    assert log =~ expected_line
  end

  # A button click as Nostrum hands it to consumers: a message component
  # interaction (type 3) on a button (component type 2).
  defp button_interaction(custom_id) do
    %Interaction{
      id: 1_300_000_000_000_000_002,
      application_id: 1_200_000_000_000_000_001,
      type: 3,
      token: "interaction-token",
      guild_id: 1_100_000_000_000_000_001,
      data: %ApplicationCommandInteractionData{custom_id: custom_id, component_type: 2}
    }
  end
end
