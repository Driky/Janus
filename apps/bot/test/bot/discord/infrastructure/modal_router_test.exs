defmodule Bot.Discord.Infrastructure.ModalRouterTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import ExUnit.CaptureLog
  import Mox

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Infrastructure.ModalRouter

  setup :set_mox_private
  setup :verify_on_exit!

  # A form's custom ID is an action, as a button's is: nothing else
  # decides where its submission goes, so a form a member had open across
  # a restart reaches the same handler after it.
  test "routes a submission to its action's handler" do
    routes = %{"draft_event" => {Bot.ModalHandlerMock, :no_event}}
    {:ok, expected_modal_id} = ButtonId.new("draft_event")
    interaction = modal_submit_interaction("draft_event")
    test_pid = self()

    stub_guild_without_admin_rights()
    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)
    stub(Bot.ServerMock, :resolve_person, fn _member -> {:error, :not_under_test} end)

    stub(Bot.ModalHandlerMock, :acknowledgement, fn _interaction, _modal_id ->
      {:answer_later, %{type: 5}}
    end)

    stub(Bot.ModalHandlerMock, :handle, fn received_interaction, modal_id, _resolution ->
      send(test_pid, {:handled, received_interaction, modal_id})
      :ok
    end)

    capture_interaction_log(fn -> ModalRouter.route(interaction, routes) end)

    assert_received {:handled, ^interaction, ^expected_modal_id}
  end

  # The handling catches whatever a form handler raises, a mock's
  # unexpected call included, so the tests that run a submission rely on
  # capture_interaction_log/1 to fail on the crash line it leaves.
  test "fails a captured submission whose form handler crashed" do
    routes = %{"draft_event" => {Bot.ModalHandlerMock, :no_event}}
    interaction = modal_submit_interaction("draft_event")

    stub_guild_without_admin_rights()
    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)
    stub(Bot.ServerMock, :resolve_person, fn _member -> {:error, :not_under_test} end)

    stub(Bot.ModalHandlerMock, :acknowledgement, fn _interaction, _modal_id ->
      {:answer_later, %{type: 5}}
    end)

    stub(Bot.ModalHandlerMock, :handle, fn _interaction, _modal_id, _resolution ->
      raise ArgumentError, "a mistake in the handler"
    end)

    assert_raise ExUnit.AssertionError, fn ->
      capture_interaction_log(fn -> ModalRouter.route(interaction, routes) end)
    end
  end

  # A form whose action was retired, or a custom ID the bot never made.
  # Discord shows that the interaction failed for a submission left
  # unanswered for 3 seconds, so the member is told, privately, instead.
  for {label, custom_id, reason} <- [
        {"an action with no route", "rsvp", "unknown_action"},
        {"a malformed custom ID", "draft_event:42:extra", "malformed"},
        {"an event ID on an action tied to no event",
         "draft_event:0193f1a2-7b3c-7def-8123-456789abcdef", "unexpected_event_id"}
      ] do
    test "answers privately that the form no longer works, and logs why: #{label}" do
      routes = %{"draft_event" => {Bot.ModalHandlerMock, :no_event}}
      interaction = modal_submit_interaction(unquote(custom_id))
      expected_response = %{type: 4, data: %{content: "This form no longer works.", flags: 64}}

      expected_line =
        "[warning] The form submission 1300000000000000006 cannot be routed, so it is " <>
          "answered that the form no longer works: custom ID #{inspect(unquote(custom_id))} " <>
          "(#{unquote(reason)})."

      test_pid = self()

      expect(Bot.DiscordApiMock, :create_interaction_response, fn received, response ->
        send(test_pid, {:answered, received, response})
        {:ok}
      end)

      expect(Bot.ModalHandlerMock, :acknowledgement, 0, fn _interaction, _modal_id ->
        {:answer_later, %{}}
      end)

      log = capture_log(fn -> ModalRouter.route(interaction, routes) end)

      assert_received {:answered, ^interaction, ^expected_response}
      assert log =~ expected_line
    end
  end
end
