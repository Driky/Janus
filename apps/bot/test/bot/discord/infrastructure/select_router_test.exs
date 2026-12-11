defmodule Bot.Discord.Infrastructure.SelectRouterTest do
  # Not async: a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import ExUnit.CaptureLog
  import Mox

  alias Bot.Discord.Infrastructure.SelectRouter

  setup :set_mox_private
  setup :verify_on_exit!

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"

  # The dropdown's action is never renamed: the lists already shown carry
  # it.
  test "routes the event list's dropdown, tied to no event" do
    expected_route = {Bot.Discord.Infrastructure.OpenListedEventSelect, :no_event}

    assert Map.fetch!(SelectRouter.routes(), "open_listed_event") == expected_route
  end

  # A dropdown whose action was retired, or a custom ID the bot never
  # made. Discord shows that the interaction failed for a pick left
  # unanswered for 3 seconds, so the member is told, privately, instead.
  for {label, custom_id, reason} <- [
        {"an action with no route", "retired_dropdown", "unknown_action"},
        {"a malformed custom ID", "open_listed_event:42:extra", "malformed"},
        {"an event ID on an action tied to no event", "open_listed_event:#{@event_id}",
         "unexpected_event_id"}
      ] do
    test "answers privately that the dropdown no longer works, and logs why: #{label}" do
      interaction = select_interaction(unquote(custom_id), [@event_id])

      expected_response = %{
        type: 4,
        data: %{content: "This dropdown no longer works.", flags: 64}
      }

      expected_line =
        "[warning] The dropdown interaction 1300000000000000012 cannot be routed, so it is " <>
          "answered that the dropdown no longer works: custom ID " <>
          "#{inspect(unquote(custom_id))} (#{unquote(reason)})."

      test_pid = self()

      expect(Bot.DiscordApiMock, :create_interaction_response, fn received, response ->
        send(test_pid, {:answered, received, response})
        {:ok}
      end)

      log = capture_log(fn -> SelectRouter.route(interaction) end)

      assert_received {:answered, ^interaction, ^expected_response}
      assert log =~ expected_line
    end
  end
end
