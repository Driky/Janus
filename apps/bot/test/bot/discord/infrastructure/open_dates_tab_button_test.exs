defmodule Bot.Discord.Infrastructure.OpenDatesTabButtonTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.DatesTab
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Infrastructure.ButtonRouter
  alias Bot.Discord.Infrastructure.DatesTabMessage

  setup :set_mox_private
  setup :verify_on_exit!

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @custom_id "open_dates_tab:#{@event_id}"

  setup do
    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response -> {:ok} end)

    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub_guild_without_admin_rights()
  end

  # The status card is public, so the click is answered privately: a
  # deferred private reply (type 5, flag 64), edited to show the tab, the
  # same one Details then Dates draws, once the server has given it.
  test "shows the Person who clicked their Dates tab, privately, and ends done" do
    interaction = button_interaction(@custom_id)
    expected_acknowledgement = %{type: 5, data: %{flags: 64}}
    expected_edit = picking() |> DatesTab.card(poll()) |> DatesTabMessage.edit()
    test_pid = self()

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:acknowledged, response})
      {:ok}
    end)

    expect(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, picking()} end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert ended == :done
    assert_received {:acknowledged, ^expected_acknowledgement}
    assert_received {:edited, ^expected_edit}
  end

  # A button drawn before the poll closed, or before the date was set, still
  # opens the tab, which says where the poll stands and takes no vote.
  for {label, change} <- [
        {"whose date poll closed since the button was drawn", :poll_closed},
        {"scheduled since the button was drawn", :date_set}
      ] do
    test "shows the Dates tab with the poll closed and no dropdown for an event #{label}" do
      interaction = button_interaction(@custom_id)
      closed = %{poll() | status: "closed"}
      event = moved_on(unquote(change), closed)
      expected_edit = event |> DatesTab.card(closed) |> DatesTabMessage.edit()
      test_pid = self()

      stub(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, event} end)
      stub(Bot.ServerMock, :get_date_poll, fn @event_id, @person_id -> {:ok, closed} end)

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
        send(test_pid, {:edited, edit})
        {:ok, %{}}
      end)

      {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert_received {:edited, ^expected_edit}
      assert DatesTab.card(event, closed).picker == nil
      assert ended == :done
    end
  end

  # The event was deleted, or the Person may not see it.
  test "says privately that the event is no longer available, and ends refused as not found" do
    interaction = button_interaction(@custom_id)
    expected_edit = %{content: DatesTab.no_longer_available()}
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

  # The tab only reads, so the member may click again: the private reply
  # says what may fix it, the public card staying as it is.
  for {label, arrangement, reason} <- [
        {"the server is unavailable", :server_unavailable, :unavailable},
        {"the server refuses", :server_rejects, :rejected},
        {"the Person could not be resolved", :person_unresolved, :unavailable},
        {"resolving the Person crashed", :resolution_crashed, :crashed},
        {"reading the poll crashes", :read_crashes, :crashed}
      ] do
    test "says privately that the Dates tab could not be shown, and ends refused, when #{label}" do
      interaction = button_interaction(@custom_id)
      reason = unquote(reason)
      expected_edit = %{content: DatesTab.not_drawn(:open, reason)}
      test_pid = self()

      arrange(unquote(arrangement))

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
        send(test_pid, {:edited, edit})
        {:ok, %{}}
      end)

      {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert_received {:edited, ^expected_edit}
      refute log =~ "bad port"
      assert ended == {:refused, reason}
    end
  end

  # For example once the interaction's token has expired, 15 minutes after
  # the click.
  test "logs a reply Discord refuses and ends done with its answer failed" do
    interaction = button_interaction(@custom_id)

    expected_line =
      "[error] Could not edit the private reply of the button interaction 1300000000000000002 " <>
        "with the dates tab: "

    stub(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, picking()} end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
      {:error, %Nostrum.Error.ApiError{status_code: 401, response: %{code: 50_027}}}
    end)

    {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert log =~ expected_line
    assert ended == {:answer_failed, :done}
  end

  # An exit is not Discord refusing: the member may have been shown the
  # tab, which the line must not hide behind a crash.
  test "logs a reply whose call crashes and ends done, with whether its answer arrived unknown" do
    interaction = button_interaction(@custom_id)

    expected_line =
      "[error] The call to Discord that edits the private reply of the button interaction " <>
        "1300000000000000002 with the dates tab crashed, so whether Discord got it is " <>
        "unknown: ** (exit) time out"

    stub(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, picking()} end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
      exit(:timeout)
    end)

    {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert log =~ expected_line
    assert ended == {:answer_unknown, :done}
  end

  defp arrange(:server_unavailable),
    do: stub(Bot.ServerMock, :get_event, fn _event_id, _person_id -> {:error, :unavailable} end)

  defp arrange(:server_rejects),
    do: stub(Bot.ServerMock, :get_event, fn _event_id, _person_id -> {:error, :rejected} end)

  defp arrange(:read_crashes),
    do:
      stub(Bot.ServerMock, :get_event, fn _event_id, _person_id ->
        raise ArgumentError, "bad port"
      end)

  defp arrange(:person_unresolved),
    do: stub(Bot.ServerMock, :resolve_person, fn _member -> {:error, :timeout} end)

  defp arrange(:resolution_crashed),
    do: stub(Bot.ServerMock, :resolve_person, fn _member -> raise ArgumentError, "bad port" end)

  # The event once its poll is `closed`, which comes with it only while it
  # picks a date.
  defp moved_on(:poll_closed, closed), do: %{picking() | date_poll: closed}
  defp moved_on(:date_set, _closed), do: %{picking() | status: "scheduled", date_poll: nil}

  # An event picking a date, which comes with its poll.
  defp picking do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "Bring something to share.",
      status: "picking_a_date",
      mode: :call_for_interest,
      schedule: nil,
      date_poll: poll()
    }
  end

  defp poll do
    %DatePoll{
      date_poll_id: "0193f1a2-7b3c-7def-8123-456789abcd01",
      status: "open",
      deadline_at: ~U[2027-06-09 16:00:00Z],
      duration_minutes: 180,
      time_zone: "Europe/Paris",
      bump_every_day: false,
      options: [
        %{
          option_id: "0193f1a2-7b3c-7def-8123-456789abcd02",
          starts_at: ~U[2027-06-12 16:00:00Z],
          yes_count: 2,
          if_needed_count: 1
        },
        %{
          option_id: "0193f1a2-7b3c-7def-8123-456789abcd03",
          starts_at: ~U[2027-06-13 16:00:00Z],
          yes_count: 0,
          if_needed_count: 0
        }
      ],
      leader: {:clear_leader, "0193f1a2-7b3c-7def-8123-456789abcd02"},
      own_answers: nil
    }
  end
end
