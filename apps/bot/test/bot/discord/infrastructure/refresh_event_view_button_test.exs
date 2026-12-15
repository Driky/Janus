defmodule Bot.Discord.Infrastructure.RefreshEventViewButtonTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.OverviewTab
  alias Bot.Discord.Domain.PersonalEventView
  alias Bot.Discord.Domain.RosterParticipant
  alias Bot.Discord.Infrastructure.ButtonRouter
  alias Bot.Discord.Infrastructure.OverviewTabMessage

  setup :set_mox_private
  setup :verify_on_exit!

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @custom_id "refresh_event_view:#{@event_id}"

  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response -> {:ok} end)

    stub_guild_without_admin_rights()
  end

  # The tab is a snapshot: a click reads the view again, for the Person
  # who clicked, and redraws the tab in place (a deferred update, type 6),
  # its Refresh included. It only reads: no forum post is drawn.
  test "reads the view again for the Person who clicked, redraws the tab in place and ends done" do
    interaction = button_interaction(@custom_id)
    cancelled_since = %{view() | event: %{view().event | status: "cancelled"}}
    expected_acknowledgement = %{type: 6}
    expected_edit = cancelled_since |> OverviewTab.card() |> OverviewTabMessage.edit()
    test_pid = self()

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:acknowledged, response})
      {:ok}
    end)

    expect(Bot.ServerMock, :get_personal_event_view, fn @event_id, person_id ->
      send(test_pid, {:read_for, person_id})
      {:ok, cancelled_since}
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:acknowledged, ^expected_acknowledgement}
    assert_received {:read_for, @person_id}
    assert_received {:edited, ^expected_edit}
    assert ended == :done
  end

  # The event was deleted, or the Person may no longer see it: the tab
  # says so, with nothing left to click.
  test "redraws the tab into a line saying the event is no longer available, and ends refused as not found" do
    interaction = button_interaction(@custom_id)
    expected_edit = %{content: OverviewTab.no_longer_available(), embeds: [], components: []}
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

  # The tab stays as it was, still true as of its last draw; a new
  # private message says the refresh failed and what may fix it.
  for {label, arrangement, expected_content, reason} <- [
        {"the server is unavailable", :server_unavailable,
         "Could not refresh this tab: the server could not be reached or failed. Try again in a moment.",
         :unavailable},
        {"the Person could not be resolved", :person_unresolved,
         "Could not refresh this tab: the server could not be reached or failed. Try again in a moment.",
         :unavailable},
        {"the server refuses", :server_rejects,
         "Could not refresh this tab: the server refused. Ask whoever runs the bot, whose log says why.",
         :rejected},
        {"resolving the Person crashed", :resolution_crashed,
         "Could not refresh this tab: something went wrong in the bot. Try again, and if it happens again, ask whoever runs the bot.",
         :crashed}
      ] do
    test "leaves the tab as it is, says privately that it could not refresh and ends refused when #{label}" do
      interaction = button_interaction(@custom_id)
      expected_message = %{content: unquote(expected_content), flags: 64}
      test_pid = self()

      arrange(unquote(arrangement))

      expect(Bot.DiscordApiMock, :edit_interaction_response, 0, fn _interaction, _edit ->
        {:ok, %{}}
      end)

      expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
        send(test_pid, {:followed_up, message})
        {:ok, %{}}
      end)

      {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert_received {:followed_up, ^expected_message}
      assert ended == {:refused, unquote(reason)}
    end
  end

  # A bug in the bot leaves the tab as it was too, and is logged without
  # the arguments its stack frames carry.
  test "says privately that the tab could not refresh, logs the crash and ends refused as crashed, when reading the view crashes" do
    interaction = button_interaction(@custom_id)
    expected_message = %{content: OverviewTab.refresh_failure(:crashed), flags: 64}

    expected_line =
      "[error] Refreshing the overview tab of the button interaction 1300000000000000002 " <>
        "crashed: "

    test_pid = self()

    stub(Bot.ServerMock, :get_personal_event_view, fn _event_id, _person_id ->
      raise ArgumentError, "bad port"
    end)

    expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
      send(test_pid, {:followed_up, message})
      {:ok}
    end)

    {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:followed_up, ^expected_message}
    assert log =~ expected_line
    refute log =~ "bad port"
    assert ended == {:refused, :crashed}
  end

  # Drawing the tab is guarded like reading the view. A server that
  # breaks the contract, answering a duration of 0 minutes, which the
  # generated client does not check, makes the tab refuse the event.
  test "says privately that the tab could not refresh, logs the crash and ends refused as crashed, when drawing the tab crashes" do
    interaction = button_interaction(@custom_id)

    unwritable = %{
      view()
      | event: %{
          view().event
          | mode: :fixed_date,
            schedule: %EventSchedule{
              starts_at: ~U[2099-12-12 18:00:00Z],
              ends_at: ~U[2099-12-12 18:00:00Z],
              time_zone: "Europe/Paris",
              duration_minutes: 0
            }
        }
    }

    expected_message = %{content: OverviewTab.refresh_failure(:crashed), flags: 64}

    expected_line =
      "[error] Refreshing the overview tab of the button interaction 1300000000000000002 " <>
        "crashed: "

    test_pid = self()

    stub(Bot.ServerMock, :get_personal_event_view, fn _event_id, _person_id ->
      {:ok, unwritable}
    end)

    expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
      send(test_pid, {:followed_up, message})
      {:ok}
    end)

    {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:followed_up, ^expected_message}
    assert log =~ expected_line
    assert ended == {:refused, :crashed}
  end

  # Discord can refuse the edit or the message, as when the tab vanished;
  # nothing can answer then, so the bot logs it.
  for {label, arrangement, expected_line, expected_outcome} <- [
        {"the redrawn tab", :edit_refused,
         "[error] Could not refresh the overview tab of the button interaction 1300000000000000002: ",
         {:answer_failed, :done}},
        {"the private notice", :notice_refused,
         "[error] Could not say that the overview tab of the button interaction 1300000000000000002 was not refreshed: ",
         {:answer_failed, {:refused, :unavailable}}}
      ] do
    test "logs that Discord refused #{label} and ends the click with its answer failed" do
      interaction = button_interaction(@custom_id)
      refusal = {:error, %Nostrum.Error.ApiError{status_code: 404, response: %{code: 10_015}}}

      arrange(unquote(arrangement))
      stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit -> refusal end)
      stub(Bot.DiscordApiMock, :create_followup_message, fn _interaction, _message -> refusal end)

      {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert log =~ unquote(expected_line)
      assert ended == unquote(Macro.escape(expected_outcome))
    end
  end

  # An exit is not Discord refusing: the edit or the message may have
  # reached it, so whether the member saw the answer is not known.
  for {label, arrangement, expected_line, expected_outcome} <- [
        {"the redrawn tab", :edit_refused,
         "[error] The call to Discord that refreshes the overview tab of the button interaction 1300000000000000002 crashed, so whether Discord got it is unknown: ** (exit) time out",
         {:answer_unknown, :done}},
        {"the private notice", :notice_refused,
         "[error] The call to Discord that says the overview tab of the button interaction 1300000000000000002 was not refreshed crashed, so whether Discord got it is unknown: ** (exit) time out",
         {:answer_unknown, {:refused, :unavailable}}}
      ] do
    test "logs that the call for #{label} crashed and ends the click with whether its answer arrived unknown" do
      interaction = button_interaction(@custom_id)

      arrange(unquote(arrangement))

      stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
        exit(:timeout)
      end)

      stub(Bot.DiscordApiMock, :create_followup_message, fn _interaction, _message ->
        exit(:timeout)
      end)

      {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert log =~ unquote(expected_line)
      refute log =~ "The handler of"
      assert ended == unquote(Macro.escape(expected_outcome))
    end
  end

  # The Dates tab's Overview draws the Overview tab in the Dates tab's
  # place, read again as Refresh reads it; a failure says it could not
  # show the Overview tab, not that it could not refresh.
  test "draws the Overview tab in place of the Dates tab, read again for the Person who clicked, and ends done" do
    interaction = button_interaction("show_overview_tab:#{@event_id}")
    expected_edit = view() |> OverviewTab.card() |> OverviewTabMessage.edit()
    test_pid = self()

    expect(Bot.ServerMock, :get_personal_event_view, fn @event_id, @person_id -> {:ok, view()} end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:edited, ^expected_edit}
    assert ended == :done
  end

  for {arrangement, reason} <- [
        {:server_unavailable, :unavailable},
        {:server_rejects, :rejected},
        {:resolution_crashed, :crashed}
      ] do
    test "leaves the Dates tab as it is, says privately that the Overview tab could not be shown and ends refused as #{reason}" do
      interaction = button_interaction("show_overview_tab:#{@event_id}")
      expected_message = %{content: OverviewTab.not_drawn_in_place(unquote(reason)), flags: 64}
      test_pid = self()

      arrange(unquote(arrangement))

      expect(Bot.DiscordApiMock, :edit_interaction_response, 0, fn _interaction, _edit ->
        {:ok, %{}}
      end)

      expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
        send(test_pid, {:followed_up, message})
        {:ok, %{}}
      end)

      {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert_received {:followed_up, ^expected_message}
      assert ended == {:refused, unquote(reason)}
    end
  end

  defp arrange(:edit_refused),
    do:
      stub(Bot.ServerMock, :get_personal_event_view, fn _event_id, _person_id ->
        {:ok, view()}
      end)

  defp arrange(:notice_refused), do: arrange(:server_unavailable)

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
