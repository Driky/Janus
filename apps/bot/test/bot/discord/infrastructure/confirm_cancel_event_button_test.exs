defmodule Bot.Discord.Infrastructure.ConfirmCancelEventButtonTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.SetupCard
  alias Bot.Discord.Infrastructure.ButtonRouter

  setup :set_mox_private
  setup :verify_on_exit!

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @custom_id "confirm_cancel_event:#{@event_id}"

  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response -> {:ok} end)

    stub_guild_without_admin_rights()
  end

  # The click updates the confirmation it sits on (a deferred update,
  # type 6): the server cancels the published event for the Person who
  # clicked, stated alone, since no role in the Discord server makes
  # anyone an organizer, and the confirmation becomes a line saying the
  # event is cancelled, with no button left. The bot draws the post from EventCancelled, not here.
  test "cancels the event for the Person who clicked, says so in place of the confirmation and ends done" do
    interaction = button_interaction(@custom_id)
    expected_acknowledgement = %{type: 6}
    expected_request = %{person_id: @person_id}

    expected_edit = %{
      content:
        "Picnic by the lake is cancelled: everyone will see it is off. " <>
          "Refresh the setup card to see it. If the card is gone, click Details on the " <>
          "event's post, then Setup card, to open it again.",
      components: []
    }

    test_pid = self()

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:acknowledged, response})
      {:ok}
    end)

    expect(Bot.ServerMock, :cancel_event, fn @event_id, request ->
      send(test_pid, {:cancelled_for, request})
      {:ok, cancelled()}
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:acknowledged, ^expected_acknowledgement}
    assert_received {:cancelled_for, ^expected_request}
    assert_received {:edited, ^expected_edit}
    assert ended == :done
  end

  # A draft the Person no longer organizes, or an event gone: nothing is
  # left to confirm, so no button stays.
  test "says the event is no longer available in place of the confirmation when the server finds none the Person may see, and ends refused" do
    interaction = button_interaction(@custom_id)
    expected_edit = %{content: "This event is no longer available to you.", components: []}
    test_pid = self()

    expect(Bot.ServerMock, :cancel_event, fn @event_id, _request -> {:error, :not_found} end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:edited, ^expected_edit}
    assert ended == {:refused, :not_found}
  end

  # The confirmation says why nothing was cancelled, with no button left:
  # the Cancel event button on the setup card asks again.
  for {label, arrangement, reason} <- [
        {"the Person is not one of its organizers", :not_an_organizer, :not_an_organizer},
        {"the event already took place", :already_took_place, :already_took_place},
        {"the server is unavailable", :server_unavailable, :unavailable},
        {"the server refuses", :server_rejects, :rejected},
        {"the Person could not be resolved", :person_unresolved, :unavailable},
        {"resolving the Person crashed", :resolution_crashed, :crashed}
      ] do
    test "says in place of the confirmation why the event was not cancelled, and ends refused, when #{label}" do
      interaction = button_interaction(@custom_id)
      reason = unquote(reason)
      expected_edit = %{content: SetupCard.cancel_failure(reason), components: []}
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
  test "says in place of the confirmation that the event was not cancelled, logs the crash and ends refused as crashed, when cancelling crashes" do
    interaction = button_interaction(@custom_id)
    expected_edit = %{content: SetupCard.cancel_failure(:crashed), components: []}

    expected_line =
      "[error] Cancelling the event of the button interaction 1300000000000000002 crashed: "

    test_pid = self()

    stub(Bot.ServerMock, :cancel_event, fn _event_id, _request ->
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

  # For example once the interaction's token has expired, 15 minutes after
  # the click: the event is cancelled, but the confirmation still asks.
  test "logs an edit of the confirmation Discord refuses and ends done with its answer failed" do
    interaction = button_interaction(@custom_id)

    expected_line =
      "[error] Could not edit the confirmation of the button interaction " <>
        "1300000000000000002 after asking to cancel: "

    stub(Bot.ServerMock, :cancel_event, fn @event_id, _request -> {:ok, cancelled()} end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
      {:error, %Nostrum.Error.ApiError{status_code: 401, response: %{code: 50_027}}}
    end)

    {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert log =~ expected_line
    assert ended == {:answer_failed, :done}
  end

  # An exit is not Discord refusing: the confirmation may have been
  # edited, and the event was cancelled, which the line must not hide
  # behind a crash.
  test "logs an edit of the confirmation whose call crashes and ends done, with whether its answer arrived unknown" do
    interaction = button_interaction(@custom_id)

    expected_line =
      "[error] The call to Discord that edits the confirmation of the button interaction " <>
        "1300000000000000002 after asking to cancel crashed, so whether Discord got it is unknown: " <>
        "** (exit) time out"

    stub(Bot.ServerMock, :cancel_event, fn @event_id, _request -> {:ok, cancelled()} end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
      exit(:timeout)
    end)

    {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert log =~ expected_line
    refute log =~ "The handler of"
    assert ended == {:answer_unknown, :done}
  end

  defp arrange(:person_unresolved),
    do: stub(Bot.ServerMock, :resolve_person, fn _member -> {:error, :timeout} end)

  defp arrange(:resolution_crashed),
    do: stub(Bot.ServerMock, :resolve_person, fn _member -> raise ArgumentError, "bad port" end)

  defp arrange(arrangement), do: stub(Bot.ServerMock, :cancel_event, refusal(arrangement))

  defp refusal(:not_an_organizer), do: fn _event_id, _request -> {:error, :not_an_organizer} end

  defp refusal(:already_took_place),
    do: fn _event_id, _request -> {:error, :already_took_place} end

  defp refusal(:server_unavailable), do: fn _event_id, _request -> {:error, :unavailable} end
  defp refusal(:server_rejects), do: fn _event_id, _request -> {:error, :rejected} end

  defp cancelled do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "Bring something to share.",
      status: "cancelled",
      mode: :call_for_interest,
      schedule: nil,
      forum_post: %EventForumPost{
        forum_channel_id: "1578694137836732426",
        post_id: "1578694137836732500"
      }
    }
  end
end
