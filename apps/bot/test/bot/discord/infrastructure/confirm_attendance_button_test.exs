defmodule Bot.Discord.Infrastructure.ConfirmAttendanceButtonTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Domain.AttendanceReply
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Infrastructure.ButtonRouter

  setup :set_mox_private
  setup :verify_on_exit!

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @custom_id "confirm_attendance:#{@event_id}"

  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response -> {:ok} end)

    stub_guild_without_admin_rights()
  end

  # The status card is public, so the click is answered privately: a
  # deferred private reply (type 5, flag 64), edited once the server has
  # recorded Going. The card itself is redrawn from the domain event, not
  # by the click.
  test "confirms the attendance of the Person who clicked, says privately they are Going and ends done" do
    interaction = button_interaction(@custom_id)
    expected_acknowledgement = %{type: 5, data: %{flags: 64}}
    expected_edit = %{content: AttendanceReply.going()}
    test_pid = self()

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:acknowledged, response})
      {:ok}
    end)

    expect(Bot.ServerMock, :confirm_attendance, fn @event_id, person_id, nil ->
      send(test_pid, {:confirmed_for, person_id})
      :ok
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert ended == :done
    assert_received {:acknowledged, ^expected_acknowledgement}
    assert_received {:confirmed_for, @person_id}
    assert_received {:edited, ^expected_edit}
  end

  # Each refusal of the server is told apart, so the member learns why and
  # what to do: an event deleted or one they may not see; a draft, which
  # has no post, so no click reaches here today, though the server still
  # answers so for one; an event that took place, is settling up, done or
  # cancelled; one whose date is not fixed yet, from a card drawn before it
  # moved or, later, a web app; and a Person who never clicked Interested.
  for {label, refusal, reply} <- [
        {"the event is no longer available", :not_found, :no_longer_available},
        {"the event is not published yet", :not_published, :not_published},
        {"the event took place or was cancelled", :no_longer_open, :no_longer_open},
        {"the event is not scheduled yet", :not_scheduled, :not_scheduled},
        {"the member is not on the roster", :not_on_roster, :not_on_roster}
      ] do
    test "says privately that #{label}, and ends refused as #{refusal}" do
      interaction = button_interaction(@custom_id)
      refusal = unquote(refusal)
      expected_edit = %{content: apply(AttendanceReply, unquote(reply), [])}
      test_pid = self()

      stub(Bot.ServerMock, :confirm_attendance, fn @event_id, @person_id, nil ->
        {:error, refusal}
      end)

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
        send(test_pid, {:edited, edit})
        {:ok, %{}}
      end)

      {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert_received {:edited, ^expected_edit}
      assert ended == {:refused, refusal}
    end
  end

  # A Going drawn for a date the event no longer has (a request or a card
  # drawn before a reschedule): nothing is recorded, and the member is
  # told the date the event has now, read as they may see it.
  test "says privately the date changed and gives the date the event has now, and ends refused as date_changed" do
    interaction = button_interaction("#{@custom_id}:5")

    schedule = %EventSchedule{
      starts_at: ~U[2026-12-19 18:00:00Z],
      ends_at: ~U[2026-12-19 21:00:00Z],
      time_zone: "Europe/Paris",
      duration_minutes: 180,
      tentative: false
    }

    expected_edit = %{content: AttendanceReply.date_changed(schedule)}
    test_pid = self()

    stub(Bot.ServerMock, :confirm_attendance, fn @event_id, @person_id, 5 ->
      {:error, :date_changed}
    end)

    stub(Bot.ServerMock, :get_event, fn @event_id, @person_id ->
      {:ok,
       %Event{
         event_id: @event_id,
         title: "Picnic by the lake",
         description: "",
         status: "scheduled",
         mode: :fixed_date,
         schedule: schedule,
         schedule_event_version: 9
       }}
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:edited, ^expected_edit}
    assert ended == {:refused, :date_changed}
  end

  # The event cannot be read once the server said the date changed (the
  # server unavailable, the read crashed): the reply still says why
  # nothing was recorded and where to answer again.
  for {label, read} <- [
        {"cannot be read", :unavailable},
        {"crashes when read", :crash}
      ] do
    test "says privately the date changed, with no date, when the event #{label} after it, and ends refused as date_changed" do
      interaction = button_interaction("#{@custom_id}:5")
      expected_edit = %{content: AttendanceReply.date_changed(nil)}
      test_pid = self()

      stub(Bot.ServerMock, :confirm_attendance, fn @event_id, @person_id, 5 ->
        {:error, :date_changed}
      end)

      arrange_read(unquote(read))

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
        send(test_pid, {:edited, edit})
        {:ok, %{}}
      end)

      {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert_received {:edited, ^expected_edit}
      assert ended == {:refused, :date_changed}
    end
  end

  # Going may or may not have been recorded, and a repeat confirmation
  # records nothing more: the member may click again.
  for {label, arrangement, reason} <- [
        {"the server is unavailable", :server_unavailable, :unavailable},
        {"the Person could not be resolved", :person_unresolved, :unavailable},
        {"resolving the Person crashed", :resolution_crashed, :crashed}
      ] do
    test "says privately that it could not confirm the attendance, and ends refused, when #{label}" do
      interaction = button_interaction(@custom_id)
      expected_edit = %{content: AttendanceReply.not_confirmed()}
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

  # A refusal does not pass with time, so the member is not told to click
  # again.
  test "says privately that it could not record the attendance, and ends refused as rejected, when the server refuses" do
    interaction = button_interaction(@custom_id)
    expected_edit = %{content: AttendanceReply.not_recorded()}
    test_pid = self()

    stub(Bot.ServerMock, :confirm_attendance, fn _event_id, _person_id, _drawn_for ->
      {:error, :rejected}
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:edited, ^expected_edit}
    assert ended == {:refused, :rejected}
  end

  # A bug in the bot is logged without the arguments its stack frames
  # carry, and the member still gets an answer.
  test "says privately that it could not confirm the attendance, logs the crash and ends refused as crashed, when confirming crashes" do
    interaction = button_interaction(@custom_id)
    expected_edit = %{content: AttendanceReply.not_confirmed()}

    expected_line =
      "[error] Confirming attendance from the button interaction 1300000000000000002 crashed: "

    test_pid = self()

    stub(Bot.ServerMock, :confirm_attendance, fn _event_id, _person_id, _drawn_for ->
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
  # the click: Going is recorded, but the member is not told.
  test "logs a reply Discord refuses and ends done with its answer failed" do
    interaction = button_interaction(@custom_id)

    expected_line =
      "[error] Could not edit the private reply of the button interaction 1300000000000000002 " <>
        "after confirming attendance: "

    stub(Bot.ServerMock, :confirm_attendance, fn @event_id, @person_id, nil -> :ok end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
      {:error, %Nostrum.Error.ApiError{status_code: 401, response: %{code: 50_027}}}
    end)

    {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert log =~ expected_line
    assert ended == {:answer_failed, :done}
  end

  # An exit is not Discord refusing: the member may have been told, and
  # Going was recorded, which the line must not hide behind a crash.
  test "logs a reply whose call crashes and ends done, with whether its answer arrived unknown" do
    interaction = button_interaction(@custom_id)

    expected_line =
      "[error] The call to Discord that edits the private reply of the button interaction " <>
        "1300000000000000002 after confirming attendance crashed, so whether Discord got it " <>
        "is unknown: ** (exit) time out"

    stub(Bot.ServerMock, :confirm_attendance, fn @event_id, @person_id, nil -> :ok end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
      exit(:timeout)
    end)

    {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert log =~ expected_line
    refute log =~ "The handler of"
    assert ended == {:answer_unknown, :done}
  end

  # A Going drawn for a scheduled event's date, on the status card or a
  # confirm request, sends the number of that date, so the server records
  # nothing once the date changed since.
  test "sends the number of the date the Going was drawn for" do
    schedule_event_version = 5
    interaction = button_interaction("#{@custom_id}:#{schedule_event_version}")
    test_pid = self()

    expect(Bot.ServerMock, :confirm_attendance, fn @event_id, @person_id, drawn_for ->
      send(test_pid, {:drawn_for, drawn_for})
      :ok
    end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit -> {:ok, %{}} end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert {ended, received_drawn_for()} == {:done, schedule_event_version}
  end

  defp received_drawn_for do
    receive do
      {:drawn_for, drawn_for} -> drawn_for
    after
      0 -> :not_sent
    end
  end

  defp arrange_read(:unavailable),
    do: stub(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:error, :unavailable} end)

  defp arrange_read(:crash),
    do:
      stub(Bot.ServerMock, :get_event, fn @event_id, @person_id ->
        raise ArgumentError, "bad read"
      end)

  defp arrange(:server_unavailable),
    do:
      stub(Bot.ServerMock, :confirm_attendance, fn _event_id, _person_id, _drawn_for ->
        {:error, :unavailable}
      end)

  defp arrange(:person_unresolved),
    do: stub(Bot.ServerMock, :resolve_person, fn _member -> {:error, :timeout} end)

  defp arrange(:resolution_crashed),
    do: stub(Bot.ServerMock, :resolve_person, fn _member -> raise ArgumentError, "bad port" end)
end
