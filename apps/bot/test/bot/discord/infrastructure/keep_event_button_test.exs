defmodule Bot.Discord.Infrastructure.KeepEventButtonTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.SetupCard
  alias Bot.Discord.Infrastructure.ButtonRouter

  setup :set_mox_private
  setup :verify_on_exit!

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @custom_id "keep_event:#{@event_id}"

  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response -> {:ok} end)

    stub_guild_without_admin_rights()
  end

  # Keep it sits on the private confirmation a click on Cancel event
  # answered, which may be stale: the click updates it in place (a
  # deferred update, type 6), reads the event for the Person who clicked,
  # as Cancel event's click does, and turns the confirmation into a line
  # saying nothing changed, from the event as it is now, with no button
  # left.
  test "reads the event and turns the confirmation into a line that nothing changed and the event is not cancelled, and ends done" do
    interaction = button_interaction(@custom_id)
    expected_acknowledgement = %{type: 6}
    expected_edit = %{content: "Nothing changed: the event is not cancelled.", components: []}
    test_pid = self()

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:acknowledged, response})
      {:ok}
    end)

    expect(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, event("scheduled")} end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:acknowledged, ^expected_acknowledgement}
    assert_received {:edited, ^expected_edit}
    assert ended == :done
  end

  # The confirmation was drawn before the event moved on: another click
  # on Yes, or another organizer, cancelled it, or the scheduler marked it
  # as took place. Keep it changed nothing, and the line says what the
  # event is now, never that it is not cancelled.
  for {status, expected_content} <- [
        {"cancelled", "Nothing changed by this click: the event was cancelled already."},
        {"took_place", "Nothing changed: the event already took place."},
        {"settling_up", "Nothing changed: the event already took place."},
        {"done", "Nothing changed: the event already took place."}
      ] do
    test "says nothing changed and what the event is now when it is #{status} since the confirmation was drawn" do
      interaction = button_interaction(@custom_id)
      expected_edit = %{content: unquote(expected_content), components: []}
      test_pid = self()

      stub(Bot.ServerMock, :get_event, fn @event_id, @person_id ->
        {:ok, event(unquote(status))}
      end)

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
        send(test_pid, {:edited, edit})
        {:ok, %{}}
      end)

      {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert_received {:edited, ^expected_edit}
      assert ended == :done
    end
  end

  # A draft the Person no longer organizes, or an event gone, which the
  # server does not tell apart.
  test "says the event is no longer available in place of the confirmation, and ends refused as not found" do
    interaction = button_interaction(@custom_id)
    expected_edit = %{content: SetupCard.no_longer_available(), components: []}
    test_pid = self()

    stub(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:error, :not_found} end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:edited, ^expected_edit}
    assert ended == {:refused, :not_found}
  end

  # Keep it changed nothing whatever the read answers, which stays true;
  # without the event, the line claims no status, and says why it could
  # not check it, in the words the other cards use for that cause.
  for {label, arrangement, expected_content, reason} <- [
        {"the server is unavailable", :server_unavailable,
         "Nothing changed. Could not check the event's status just now: the server could not be reached or failed. Try again in a moment.",
         :unavailable},
        {"the Person could not be resolved", :person_unresolved,
         "Nothing changed. Could not check the event's status just now: the server could not be reached or failed. Try again in a moment.",
         :unavailable},
        {"the server refuses", :server_rejects,
         "Nothing changed. Could not check the event's status just now: the server refused. Ask whoever runs the bot, whose log says why.",
         :rejected},
        {"resolving the Person crashed", :resolution_crashed,
         "Nothing changed. Could not check the event's status just now: something went wrong in the bot. Try again, and if it happens again, ask whoever runs the bot.",
         :crashed}
      ] do
    test "says nothing changed without claiming a status, and ends refused, when #{label}" do
      interaction = button_interaction(@custom_id)
      expected_edit = %{content: unquote(expected_content), components: []}
      test_pid = self()

      arrange(unquote(arrangement))

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
        send(test_pid, {:edited, edit})
        {:ok, %{}}
      end)

      {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert_received {:edited, ^expected_edit}
      assert ended == {:refused, unquote(reason)}
    end
  end

  # A bug in the bot is logged without the arguments its stack frames
  # carry, and the member still gets an answer that claims no status.
  test "says nothing changed without claiming a status, logs the crash and ends refused as crashed, when reading crashes" do
    interaction = button_interaction(@custom_id)
    expected_edit = %{content: SetupCard.kept_unchecked(:crashed), components: []}

    expected_line =
      "[error] Reading the event the Keep it of the button interaction 1300000000000000002 " <>
        "keeps crashed: "

    test_pid = self()

    stub(Bot.ServerMock, :get_event, fn _event_id, _person_id ->
      raise ArgumentError, "bad port"
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:edited, ^expected_edit}
    assert log =~ expected_line
    refute log =~ "bad port"
    assert ended == {:refused, :crashed}
  end

  # For example once the interaction's token has expired; nothing can
  # answer then, so the bot logs it. An exit is not Discord refusing: the
  # edit may have reached it, so whether the member saw it is not known.
  for {label, edit_answer, expected_line, expected_outcome} <- [
        {"Discord refuses",
         {:error, %Nostrum.Error.ApiError{status_code: 401, response: %{code: 50_027}}},
         "[error] Could not edit the confirmation of the button interaction 1300000000000000002 after keeping the event: ",
         {:answer_failed, :done}},
        {"the call crashes", :exit,
         "[error] The call to Discord that edits the confirmation of the button interaction 1300000000000000002 after keeping the event crashed, so whether Discord got it is unknown: ** (exit) time out",
         {:answer_unknown, :done}}
      ] do
    test "logs an edit of the confirmation #{label} and ends with how its answer went" do
      interaction = button_interaction(@custom_id)

      stub(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, event("scheduled")} end)
      arrange_edit(unquote(Macro.escape(edit_answer)))

      {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert log =~ unquote(expected_line)
      refute log =~ "The handler of"
      assert ended == unquote(Macro.escape(expected_outcome))
    end
  end

  defp arrange_edit(:exit),
    do:
      stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
        exit(:timeout)
      end)

  defp arrange_edit(refusal),
    do:
      stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit -> refusal end)

  defp arrange(:server_unavailable),
    do: stub(Bot.ServerMock, :get_event, fn _event_id, _person_id -> {:error, :unavailable} end)

  defp arrange(:server_rejects),
    do: stub(Bot.ServerMock, :get_event, fn _event_id, _person_id -> {:error, :rejected} end)

  defp arrange(:person_unresolved),
    do: stub(Bot.ServerMock, :resolve_person, fn _member -> {:error, :timeout} end)

  defp arrange(:resolution_crashed),
    do: stub(Bot.ServerMock, :resolve_person, fn _member -> raise ArgumentError, "bad port" end)

  defp event(status) do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "Bring something to share.",
      status: status,
      mode: :call_for_interest,
      schedule: nil
    }
  end
end
