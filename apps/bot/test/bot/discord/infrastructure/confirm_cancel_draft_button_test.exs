defmodule Bot.Discord.Infrastructure.ConfirmCancelDraftButtonTest do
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
  @custom_id "confirm_cancel_draft:#{@event_id}"

  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response -> {:ok} end)

    stub_guild_without_admin_rights()
  end

  # The organizer consented to cancel a private draft: the server cancels
  # it only while it is still one (only_while_draft), and the confirmation
  # becomes a line saying it is cancelled, as Yes on any confirmation does.
  test "cancels the draft only while it is a draft, for the Person who clicked, says so in place of the confirmation and ends done" do
    interaction = button_interaction(@custom_id)
    expected_acknowledgement = %{type: 6}
    expected_request = %{person_id: @person_id, only_while_draft: true}

    expected_edit = %{
      content:
        "Picnic by the lake is cancelled: it was a draft, and nobody but its organizers " <>
          "ever sees it. Refresh the setup card to see it.",
      components: []
    }

    test_pid = self()

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:acknowledged, response})
      {:ok}
    end)

    expect(Bot.ServerMock, :cancel_event, fn @event_id, request ->
      send(test_pid, {:cancelled_for, request})
      {:ok, cancelled_draft()}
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

  # Someone published the draft and someone cancelled it before this
  # click: the server answers the event as it is, cancelled, recording
  # nothing, so this click made no public cancel and must not read as one.
  test "says nothing was cancelled by this click and the event was cancelled already, when the draft was published and cancelled since" do
    interaction = button_interaction(@custom_id)

    expected_edit = %{
      content: "Nothing was cancelled by this click: the event was cancelled already.",
      components: []
    }

    test_pid = self()

    stub(Bot.ServerMock, :cancel_event, fn @event_id, _request ->
      {:ok, %{published() | status: "cancelled"}}
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:edited, ^expected_edit}
    assert ended == {:refused, :already_cancelled}
  end

  # The draft was published between the confirmation and the click:
  # cancelling it now would be public, which the organizer never agreed
  # to. Nothing is cancelled, and the confirmation becomes the one for a
  # published event, read now, so they can consent to that instead.
  test "turns the confirmation into the one for a published event, saying nothing was cancelled, when the draft was published since" do
    interaction = button_interaction(@custom_id)

    expected_content =
      "Nothing was cancelled: this event was published since you were asked. " <>
        "Cancel Picnic by the lake? Everyone will see it is off, and this cannot be undone."

    expected_custom_ids = ["confirm_cancel_event:#{@event_id}", "keep_event:#{@event_id}"]
    test_pid = self()

    stub(Bot.ServerMock, :cancel_event, fn @event_id, _request ->
      {:error, :no_longer_a_draft}
    end)

    expect(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, published()} end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:edited, %{content: content, components: [%{components: buttons}]}}
    assert {content, Enum.map(buttons, & &1.custom_id)} == {expected_content, expected_custom_ids}
    assert ended == {:refused, :no_longer_a_draft}
  end

  # Nothing was cancelled, which stays true, but the confirmation for the
  # event as it is now cannot be drawn without reading it: the setup
  # card's Cancel event asks again. A crash is logged without the
  # arguments its stack frames carry.
  for {label, arrangement} <- [
        {"the server is unavailable", :read_unavailable},
        {"the server refuses", :read_rejected},
        {"reading crashes", :read_crashes}
      ] do
    test "says nothing was cancelled since the draft was published, with no button left, when reading it again fails because #{label}" do
      interaction = button_interaction(@custom_id)

      expected_edit = %{
        content:
          "Nothing was cancelled: this event was published since you were asked. " <>
            "Cancel event on the setup card asks again. If the card is gone, click Details on " <>
            "the event's post, then Setup card, to open it again.",
        components: []
      }

      test_pid = self()

      stub(Bot.ServerMock, :cancel_event, fn @event_id, _request ->
        {:error, :no_longer_a_draft}
      end)

      arrange_read(unquote(arrangement))

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
        send(test_pid, {:edited, edit})
        {:ok, %{}}
      end)

      {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert_received {:edited, ^expected_edit}
      refute log =~ "bad port"
      assert ended == {:refused, :no_longer_a_draft}
    end
  end

  # No event the Person may see once read again: there is nothing to ask
  # about any more, so no button is left.
  test "says the event is no longer available, with no button left, when the event a draft's yes found published since is not found again" do
    interaction = button_interaction(@custom_id)
    expected_edit = %{content: SetupCard.no_longer_available(), components: []}
    test_pid = self()

    stub(Bot.ServerMock, :cancel_event, fn @event_id, _request ->
      {:error, :no_longer_a_draft}
    end)

    stub(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:error, :not_found} end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:edited, ^expected_edit}
    assert ended == {:refused, :not_found}
  end

  # Drawing the confirmation is guarded like reading the event. A server
  # that breaks the contract, answering an event with no title, which the
  # generated client does not check, makes the confirmation refuse it.
  test "says nothing was cancelled, with no button left, and logs the crash, when drawing the confirmation asked again crashes" do
    interaction = button_interaction(@custom_id)
    untitled = %{published() | title: nil}

    expected_edit = %{
      content:
        "Nothing was cancelled: this event was published since you were asked. " <>
          "Cancel event on the setup card asks again. If the card is gone, click Details on " <>
          "the event's post, then Setup card, to open it again.",
      components: []
    }

    expected_line =
      "[error] Asking again to confirm the cancel of the button interaction " <>
        "1300000000000000002, whose draft was published since, crashed: "

    test_pid = self()

    stub(Bot.ServerMock, :cancel_event, fn @event_id, _request ->
      {:error, :no_longer_a_draft}
    end)

    stub(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, untitled} end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:edited, ^expected_edit}
    assert log =~ expected_line
    assert ended == {:refused, :no_longer_a_draft}
  end

  # Published, then cancelled or marked as took place before the event is
  # read again: there is nothing left to confirm, so no button is offered.
  for {label, status, reason} <- [
        {"cancelled", "cancelled", :already_cancelled},
        {"marked as took place", "took_place", :already_took_place}
      ] do
    test "says nothing was cancelled and why nothing can be confirmed, with no button left, when the event read again was #{label} since" do
      interaction = button_interaction(@custom_id)
      moved_on = %{published() | status: unquote(status)}

      expected_edit = %{
        content:
          "Nothing was cancelled: this event was published since you were asked. " <>
            SetupCard.cancel_failure(unquote(reason)),
        components: []
      }

      test_pid = self()

      stub(Bot.ServerMock, :cancel_event, fn @event_id, _request ->
        {:error, :no_longer_a_draft}
      end)

      stub(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, moved_on} end)

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
        send(test_pid, {:edited, edit})
        {:ok, %{}}
      end)

      {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert_received {:edited, ^expected_edit}
      assert ended == {:refused, :no_longer_a_draft}
    end
  end

  defp arrange_read(:read_unavailable),
    do: stub(Bot.ServerMock, :get_event, fn _event_id, _person_id -> {:error, :unavailable} end)

  defp arrange_read(:read_rejected),
    do: stub(Bot.ServerMock, :get_event, fn _event_id, _person_id -> {:error, :rejected} end)

  defp arrange_read(:read_crashes),
    do:
      stub(Bot.ServerMock, :get_event, fn _event_id, _person_id ->
        raise ArgumentError, "bad port"
      end)

  defp published do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "Bring something to share.",
      status: "gauging_interest",
      mode: :call_for_interest,
      schedule: nil,
      forum_post: %EventForumPost{
        forum_channel_id: "1578694137836732426",
        post_id: "1578694137836732500"
      }
    }
  end

  defp cancelled_draft do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "Bring something to share.",
      status: "cancelled",
      mode: :call_for_interest,
      schedule: nil,
      forum_post: nil
    }
  end
end
