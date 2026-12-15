defmodule Bot.Discord.Infrastructure.OpenEventViewButtonTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.OverviewTab
  alias Bot.Discord.Domain.PersonalEventView
  alias Bot.Discord.Domain.RosterParticipant
  alias Bot.Discord.Infrastructure.ButtonRouter
  alias Bot.Discord.Infrastructure.OverviewTabMessage

  setup :set_mox_private
  setup :verify_on_exit!

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @custom_id "open_event_view:#{@event_id}"

  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response -> {:ok} end)

    stub_guild_without_admin_rights()
  end

  # The status card is public, so the click is answered privately: a
  # deferred private reply (type 5, flag 64), edited to show the view once
  # the server has given it.
  test "shows the Person who clicked their personal event view, privately, on its Overview tab, and ends done" do
    interaction = button_interaction(@custom_id)
    view = view()
    expected_acknowledgement = %{type: 5, data: %{flags: 64}}
    expected_edit = view |> OverviewTab.card() |> OverviewTabMessage.edit()
    test_pid = self()

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:acknowledged, response})
      {:ok}
    end)

    expect(Bot.ServerMock, :get_personal_event_view, fn @event_id, person_id ->
      send(test_pid, {:read_for, person_id})
      {:ok, view}
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert ended == :done
    assert_received {:acknowledged, ^expected_acknowledgement}
    assert_received {:read_for, @person_id}
    assert_received {:edited, ^expected_edit}
  end

  # The event was deleted, or the Person may not see it.
  test "says privately that the event is no longer available, and ends refused as not found" do
    interaction = button_interaction(@custom_id)
    expected_edit = %{content: OverviewTab.no_longer_available()}
    test_pid = self()

    stub(Bot.ServerMock, :get_personal_event_view, fn @event_id, @person_id ->
      {:error, :not_found}
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:edited, ^expected_edit}
    assert ended == {:refused, :not_found}
  end

  # The view only reads, so the member may click again: the reply says
  # what may fix it, as a refused refresh of a setup card does.
  for {label, arrangement, reason} <- [
        {"the server is unavailable", :server_unavailable, :unavailable},
        {"the server refuses", :server_rejects, :rejected},
        {"the Person could not be resolved", :person_unresolved, :unavailable},
        {"resolving the Person crashed", :resolution_crashed, :crashed}
      ] do
    test "says privately that it could not show the event, and ends refused, when #{label}" do
      interaction = button_interaction(@custom_id)
      reason = unquote(reason)
      expected_edit = %{content: OverviewTab.not_shown(reason)}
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
  test "says privately that it could not show the event, logs the crash and ends refused as crashed, when reading crashes" do
    interaction = button_interaction(@custom_id)
    expected_edit = %{content: OverviewTab.not_shown(:crashed)}

    expected_line =
      "[error] Showing the personal event view of the button interaction " <>
        "1300000000000000002 crashed: "

    test_pid = self()

    stub(Bot.ServerMock, :get_personal_event_view, fn _event_id, _person_id ->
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
  # the click.
  test "logs a reply Discord refuses and ends done with its answer failed" do
    interaction = button_interaction(@custom_id)
    view = view()

    expected_line =
      "[error] Could not edit the private reply of the button interaction 1300000000000000002 " <>
        "with the personal event view: "

    stub(Bot.ServerMock, :get_personal_event_view, fn @event_id, @person_id -> {:ok, view} end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
      {:error, %Nostrum.Error.ApiError{status_code: 401, response: %{code: 50_027}}}
    end)

    {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert log =~ expected_line
    assert ended == {:answer_failed, :done}
  end

  # An exit is not Discord refusing: the member may have been shown the
  # view, which the line must not hide behind a crash.
  test "logs a reply whose call crashes and ends done, with whether its answer arrived unknown" do
    interaction = button_interaction(@custom_id)
    view = view()

    expected_line =
      "[error] The call to Discord that edits the private reply of the button interaction " <>
        "1300000000000000002 with the personal event view crashed, so whether Discord got it " <>
        "is unknown: ** (exit) time out"

    stub(Bot.ServerMock, :get_personal_event_view, fn @event_id, @person_id -> {:ok, view} end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
      exit(:timeout)
    end)

    {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert log =~ expected_line
    refute log =~ "The handler of"
    assert ended == {:answer_unknown, :done}
  end

  defp arrange(:server_unavailable),
    do:
      stub(Bot.ServerMock, :get_personal_event_view, fn _event_id, _person_id ->
        {:error, :unavailable}
      end)

  defp arrange(:server_rejects),
    do:
      stub(Bot.ServerMock, :get_personal_event_view, fn _event_id, _person_id ->
        {:error, :rejected}
      end)

  defp arrange(:person_unresolved),
    do: stub(Bot.ServerMock, :resolve_person, fn _member -> {:error, :timeout} end)

  defp arrange(:resolution_crashed),
    do: stub(Bot.ServerMock, :resolve_person, fn _member -> raise ArgumentError, "bad port" end)

  defp view do
    %PersonalEventView{
      person_id: @person_id,
      event: %Event{
        event_id: @event_id,
        title: "Picnic by the lake",
        description: "Bring something to share.",
        status: "gauging_interest",
        mode: :call_for_interest,
        schedule: nil
      },
      participation_status: "interested",
      roster: [
        %RosterParticipant{
          person_id: @person_id,
          display_name: "Ada",
          discord_user_id: "80351110224678912",
          status: "interested"
        }
      ]
    }
  end
end
