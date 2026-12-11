defmodule Bot.Discord.Infrastructure.CancelEventButtonTest do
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
  @custom_id "cancel_event:#{@event_id}"

  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response -> {:ok} end)

    stub_guild_without_admin_rights()
  end

  # Cancelling is public and cannot be undone, so the click cancels
  # nothing: it is answered privately (a deferred private reply, type 5,
  # flag 64), then the reply asks to confirm, naming the event as the
  # Person who clicked may see it.
  test "answers privately with a confirmation naming the event, cancelling nothing, and ends done" do
    interaction = button_interaction(@custom_id)
    expected_acknowledgement = %{type: 5, data: %{flags: 64}}

    expected_edit = %{
      content:
        "Cancel Picnic by the lake? Everyone will see it is off, and this cannot be undone.",
      components: [
        %{
          type: 1,
          components: [
            %{
              type: 2,
              style: 4,
              label: "Yes, cancel it",
              custom_id: "confirm_cancel_event:#{@event_id}"
            },
            %{type: 2, style: 2, label: "Keep it", custom_id: "keep_event:#{@event_id}"}
          ]
        }
      ]
    }

    test_pid = self()

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:acknowledged, response})
      {:ok}
    end)

    expect(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, scheduled()} end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:acknowledged, ^expected_acknowledgement}
    assert_received {:edited, ^expected_edit}
    assert ended == :done
  end

  # A draft the Person no longer organizes, or an event gone: there is
  # nothing to confirm.
  test "answers that the event is no longer available when the server finds none the Person may see, and ends refused" do
    interaction = button_interaction(@custom_id)
    expected_edit = %{content: "This event is no longer available to you."}
    test_pid = self()

    expect(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:error, :not_found} end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:edited, ^expected_edit}
    assert ended == {:refused, :not_found}
  end

  # A setup card drawn before the event was cancelled still shows the
  # button: the event just read says there is nothing left to cancel, so
  # the reply says so rather than ask to confirm.
  test "answers that the event is cancelled already, asking nothing, and ends refused" do
    interaction = button_interaction(@custom_id)
    expected_edit = %{content: "Could not cancel this event: it is cancelled already."}
    test_pid = self()

    expect(Bot.ServerMock, :get_event, fn @event_id, @person_id ->
      {:ok, %{scheduled() | status: "cancelled"}}
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:edited, ^expected_edit}
    assert ended == {:refused, :already_cancelled}
  end

  # A setup card drawn before the event took place still shows the
  # button: only an event before Took place can be cancelled, so the reply
  # says so rather than ask to confirm.
  for status <- ["took_place", "settling_up", "done"] do
    test "answers that an event whose status is #{status} can no longer be cancelled, asking nothing, and ends refused" do
      interaction = button_interaction(@custom_id)

      expected_edit = %{
        content:
          "Could not cancel this event: it already took place, and only an event that has " <>
            "not can be cancelled."
      }

      test_pid = self()

      expect(Bot.ServerMock, :get_event, fn @event_id, @person_id ->
        {:ok, %{scheduled() | status: unquote(status)}}
      end)

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
        send(test_pid, {:edited, edit})
        {:ok, %{}}
      end)

      {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert_received {:edited, ^expected_edit}
      assert ended == {:refused, :already_took_place}
    end
  end

  # Nothing is cancelled, and the member may click again: the reply says
  # what may fix it, as a refused cancel does.
  for {label, arrangement, reason} <- [
        {"the server is unavailable", :server_unavailable, :unavailable},
        {"the server refuses", :server_rejects, :rejected},
        {"the Person could not be resolved", :person_unresolved, :unavailable},
        {"resolving the Person crashed", :resolution_crashed, :crashed}
      ] do
    test "says privately that it could not cancel the event, and ends refused, when #{label}" do
      interaction = button_interaction(@custom_id)
      reason = unquote(reason)
      expected_edit = %{content: SetupCard.cancel_failure(reason)}
      test_pid = self()

      arrange(unquote(arrangement))

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
        send(test_pid, {:edited, edit})
        {:ok, %{}}
      end)

      {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert_received {:edited, ^expected_edit}
      assert ended == {:refused, reason}
    end
  end

  # A bug in the bot is logged without the arguments its stack frames
  # carry, and the member still gets an answer.
  test "says privately that it could not cancel the event, logs the crash and ends refused as crashed, when reading crashes" do
    interaction = button_interaction(@custom_id)
    expected_edit = %{content: SetupCard.cancel_failure(:crashed)}

    expected_line =
      "[error] Asking to confirm the cancel of the button interaction " <>
        "1300000000000000002 crashed: "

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

  # For example once the interaction's token has expired: the member sees
  # the private reply still thinking, and nothing was cancelled.
  test "logs a reply Discord refuses and ends done with its answer failed" do
    interaction = button_interaction(@custom_id)

    expected_line =
      "[error] Could not edit the private reply of the button interaction " <>
        "1300000000000000002 that asks to confirm a cancel: "

    stub(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, scheduled()} end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
      {:error, %Nostrum.Error.ApiError{status_code: 401, response: %{code: 50_027}}}
    end)

    {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert log =~ expected_line
    assert ended == {:answer_failed, :done}
  end

  test "logs a reply whose call crashes and ends done, with whether its answer arrived unknown" do
    interaction = button_interaction(@custom_id)

    expected_line =
      "[error] The call to Discord that edits the private reply of the button interaction " <>
        "1300000000000000002 that asks to confirm a cancel crashed, so whether Discord got " <>
        "it is unknown: ** (exit) time out"

    stub(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, scheduled()} end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
      exit(:timeout)
    end)

    {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert log =~ expected_line
    refute log =~ "The handler of"
    assert ended == {:answer_unknown, :done}
  end

  defp arrange(:server_unavailable),
    do: stub(Bot.ServerMock, :get_event, fn _event_id, _person_id -> {:error, :unavailable} end)

  defp arrange(:server_rejects),
    do: stub(Bot.ServerMock, :get_event, fn _event_id, _person_id -> {:error, :rejected} end)

  defp arrange(:person_unresolved),
    do: stub(Bot.ServerMock, :resolve_person, fn _member -> {:error, :timeout} end)

  defp arrange(:resolution_crashed),
    do: stub(Bot.ServerMock, :resolve_person, fn _member -> raise ArgumentError, "bad port" end)

  defp scheduled do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "Bring something to share.",
      status: "scheduled",
      mode: :call_for_interest,
      schedule: nil
    }
  end
end
