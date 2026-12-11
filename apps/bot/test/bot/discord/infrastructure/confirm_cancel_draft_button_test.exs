defmodule Bot.Discord.Infrastructure.ConfirmCancelDraftButtonTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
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
