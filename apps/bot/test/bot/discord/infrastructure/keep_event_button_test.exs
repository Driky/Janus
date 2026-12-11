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
