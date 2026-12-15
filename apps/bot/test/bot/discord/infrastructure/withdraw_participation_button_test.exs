defmodule Bot.Discord.Infrastructure.WithdrawParticipationButtonTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.OverviewTab
  alias Bot.Discord.Domain.PersonalEventView
  alias Bot.Discord.Domain.RosterParticipant
  alias Bot.Discord.Domain.WithdrawReply
  alias Bot.Discord.Infrastructure.ButtonRouter
  alias Bot.Discord.Infrastructure.OverviewTabMessage

  setup :set_mox_private
  setup :verify_on_exit!

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @custom_id "withdraw:#{@event_id}"

  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response -> {:ok} end)

    stub_guild_without_admin_rights()
  end

  # The click withdraws the Person who clicked, then reads their view
  # again and redraws the tab in place (a deferred update, type 6), now
  # showing them Withdrawn, with no Withdraw. No confirmation step: the
  # click withdraws. The organizers are told from the domain event, not
  # by the click.
  test "withdraws the Person who clicked, reads the view again, redraws the tab in place and ends done" do
    interaction = button_interaction(@custom_id)
    withdrawn = %{view() | participation_status: "withdrawn", roster: []}
    expected_acknowledgement = %{type: 6}
    expected_edit = withdrawn |> OverviewTab.card() |> OverviewTabMessage.edit()
    test_pid = self()

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:acknowledged, response})
      {:ok}
    end)

    expect(Bot.ServerMock, :withdraw_participation, fn @event_id, person_id ->
      send(test_pid, {:withdrawn, person_id})
      :ok
    end)

    expect(Bot.ServerMock, :get_personal_event_view, fn @event_id, person_id ->
      send(test_pid, {:read_for, person_id})
      {:ok, withdrawn}
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:acknowledged, ^expected_acknowledgement}
    assert_received {:withdrawn, @person_id}
    assert_received {:read_for, @person_id}
    assert_received {:edited, ^expected_edit}
    assert ended == :done
  end

  # Each refusal of the server is told apart, privately, so the member
  # learns why, and the tab stays as it was, still true as of its last
  # draw: an event deleted or one they may not see; a draft, which has no
  # roster, so no tab offers Withdraw on one, though the server still
  # answers so; an event that took place, is settling up, done or
  # cancelled since the tab was drawn; and a member no longer on the
  # roster, who declined on the status card since.
  for {label, refusal, reply} <- [
        {"the event is no longer available", :not_found, :no_longer_available},
        {"the event is not published yet", :not_published, :not_published},
        {"the event took place or was cancelled", :no_longer_open, :no_longer_open},
        {"the member is not on the roster", :not_on_roster, :not_on_roster}
      ] do
    test "leaves the tab as it is, says privately that #{label}, and ends refused as #{refusal}" do
      interaction = button_interaction(@custom_id)
      refusal = unquote(refusal)
      expected_message = %{content: apply(WithdrawReply, unquote(reply), []), flags: 64}
      test_pid = self()

      stub(Bot.ServerMock, :withdraw_participation, fn @event_id, @person_id ->
        {:error, refusal}
      end)

      expect(Bot.ServerMock, :get_personal_event_view, 0, fn _event_id, _person_id ->
        {:ok, view()}
      end)

      expect(Bot.DiscordApiMock, :edit_interaction_response, 0, fn _interaction, _edit ->
        {:ok, %{}}
      end)

      expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
        send(test_pid, {:followed_up, message})
        {:ok, %{}}
      end)

      {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert_received {:followed_up, ^expected_message}
      assert ended == {:refused, refusal}
    end
  end

  # The withdrawal may or may not have been recorded, and a repeat
  # withdrawal records nothing more: the member may click again. The tab
  # stays as it was.
  for {label, arrangement, reason} <- [
        {"the server is unavailable", :server_unavailable, :unavailable},
        {"the Person could not be resolved", :person_unresolved, :unavailable},
        {"resolving the Person crashed", :resolution_crashed, :crashed}
      ] do
    test "leaves the tab as it is, says privately that it could not withdraw the member, and ends refused, when #{label}" do
      interaction = button_interaction(@custom_id)
      expected_message = %{content: WithdrawReply.not_confirmed(), flags: 64}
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

  # A refusal (a wrong API token, a Person gone, a conflict this bot does
  # not know) does not pass with time, so the member is not told to click
  # again but to ask whoever runs the bot.
  test "leaves the tab as it is, says privately that it could not record the withdrawal, and ends refused as rejected, when the server refuses" do
    interaction = button_interaction(@custom_id)
    expected_message = %{content: WithdrawReply.not_recorded(), flags: 64}
    test_pid = self()

    stub(Bot.ServerMock, :withdraw_participation, fn _event_id, _person_id ->
      {:error, :rejected}
    end)

    expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
      send(test_pid, {:followed_up, message})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:followed_up, ^expected_message}
    assert ended == {:refused, :rejected}
  end

  # A bug in the bot still gets the member an answer, and is logged without
  # the arguments its stack frames carry.
  test "says privately that it could not withdraw the member, logs the crash and ends refused as crashed, when withdrawing crashes" do
    interaction = button_interaction(@custom_id)
    expected_message = %{content: WithdrawReply.not_confirmed(), flags: 64}

    expected_line =
      "[error] Withdrawing from the button interaction 1300000000000000002 crashed: "

    test_pid = self()

    stub(Bot.ServerMock, :withdraw_participation, fn _event_id, _person_id ->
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

  # The server recorded the withdrawal, but the view could not be read
  # again for the tab, or the tab could not be drawn: the tab stays as it
  # was, now out of date, and a private message says the member withdrew
  # and that Refresh shows where they stand. The click did what it was
  # for, so it ends done.
  for {label, arrangement} <- [
        {"the server is unavailable", :read_unavailable},
        {"the server refuses", :read_rejected},
        {"the event is no longer available", :read_not_found},
        {"reading it crashes", :read_crashed}
      ] do
    test "says privately the member withdrew and the tab could not be redrawn, and ends done, when reading the view again fails because #{label}" do
      interaction = button_interaction(@custom_id)
      expected_message = %{content: WithdrawReply.withdrawn_tab_not_redrawn(), flags: 64}
      test_pid = self()

      stub(Bot.ServerMock, :withdraw_participation, fn _event_id, _person_id -> :ok end)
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
      assert ended == :done
    end
  end

  # Discord can refuse the edit or the message, as when the tab vanished;
  # nothing can answer then, so the bot logs it.
  for {label, arrangement, expected_line, expected_outcome} <- [
        {"the redrawn tab", :withdrawn,
         "[error] Could not redraw the overview tab after a withdrawal from the button interaction 1300000000000000002: ",
         {:answer_failed, :done}},
        {"the private message", :server_unavailable,
         "[error] Could not answer the withdrawal from the button interaction 1300000000000000002 privately: ",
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
        {"the redrawn tab", :withdrawn,
         "[error] The call to Discord that redraws the overview tab after a withdrawal from the button interaction 1300000000000000002 crashed, so whether Discord got it is unknown: ** (exit) time out",
         {:answer_unknown, :done}},
        {"the private message", :server_unavailable,
         "[error] The call to Discord that answers the withdrawal from the button interaction 1300000000000000002 privately crashed, so whether Discord got it is unknown: ** (exit) time out",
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

  defp arrange(:withdrawn) do
    stub(Bot.ServerMock, :withdraw_participation, fn _event_id, _person_id -> :ok end)
    read_view_answers({:ok, %{view() | participation_status: "withdrawn", roster: []}})
  end

  defp arrange(:read_unavailable), do: read_view_answers({:error, :unavailable})
  defp arrange(:read_rejected), do: read_view_answers({:error, :rejected})
  defp arrange(:read_not_found), do: read_view_answers({:error, :not_found})

  defp arrange(:read_crashed),
    do:
      stub(Bot.ServerMock, :get_personal_event_view, fn _event_id, _person_id ->
        raise ArgumentError, "bad port"
      end)

  defp arrange(:server_unavailable),
    do:
      stub(Bot.ServerMock, :withdraw_participation, fn _event_id, _person_id ->
        {:error, :unavailable}
      end)

  defp arrange(:person_unresolved),
    do: stub(Bot.ServerMock, :resolve_person, fn _member -> {:error, :timeout} end)

  defp arrange(:resolution_crashed),
    do: stub(Bot.ServerMock, :resolve_person, fn _member -> raise ArgumentError, "bad port" end)

  defp read_view_answers(answer),
    do: stub(Bot.ServerMock, :get_personal_event_view, fn _event_id, _person_id -> answer end)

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
