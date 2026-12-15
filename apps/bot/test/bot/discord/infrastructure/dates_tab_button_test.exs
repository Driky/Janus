defmodule Bot.Discord.Infrastructure.DatesTabButtonTest do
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

  setup do
    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response -> {:ok} end)

    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub_guild_without_admin_rights()
  end

  # Dates on the Overview tab, and the Dates tab's Refresh, read the event
  # again for the Person who clicked and draw the tab in place (a
  # deferred update, type 6). An event picking a date comes with its poll.
  for action <- ["show_dates_tab", "refresh_dates_tab"] do
    test "#{action} draws the Dates tab of an event picking a date in place, with the poll read with it, and ends done" do
      interaction = button_interaction("#{unquote(action)}:#{@event_id}")
      event = %{picking() | date_poll: poll()}
      expected_edit = event |> DatesTab.card(poll()) |> DatesTabMessage.edit()
      test_pid = self()

      expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
        send(test_pid, {:acknowledged, response})
        {:ok}
      end)

      expect(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, event} end)
      expect(Bot.ServerMock, :get_date_poll, 0, fn _event_id, _person_id -> {:ok, poll()} end)

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
        send(test_pid, {:edited, edit})
        {:ok, %{}}
      end)

      {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert_received {:acknowledged, %{type: 6}}
      assert_received {:edited, ^expected_edit}
      assert ended == :done
    end
  end

  # An event no longer picking a date still has the poll it was picking
  # with: it is read in a second call, and the tab shows it closed, with
  # no dropdown.
  test "reads the poll of an event no longer picking a date in a second call, and draws it closed" do
    interaction = button_interaction("show_dates_tab:#{@event_id}")
    cancelled = %{picking() | status: "cancelled"}
    closed = %{poll() | status: "closed"}
    expected_edit = cancelled |> DatesTab.card(closed) |> DatesTabMessage.edit()
    test_pid = self()

    expect(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, cancelled} end)
    expect(Bot.ServerMock, :get_date_poll, fn @event_id, @person_id -> {:ok, closed} end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:edited, ^expected_edit}

    refute Enum.any?(expected_edit.components, fn row ->
             Enum.any?(row.components, &(&1.type == 3))
           end)

    assert ended == :done
  end

  test "draws a tab saying no date poll was opened for an event that never had one" do
    interaction = button_interaction("show_dates_tab:#{@event_id}")
    gauging = %{picking() | status: "gauging_interest"}
    expected_edit = gauging |> DatesTab.card(nil) |> DatesTabMessage.edit()
    test_pid = self()

    expect(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, gauging} end)
    expect(Bot.ServerMock, :get_date_poll, fn @event_id, @person_id -> {:error, :no_poll} end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:edited, ^expected_edit}
    assert ended == :done
  end

  test "redraws the tab into a line saying the event is no longer available, and ends refused as not found" do
    interaction = button_interaction("refresh_dates_tab:#{@event_id}")
    expected_edit = %{content: DatesTab.no_longer_available(), embeds: [], components: []}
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

  # The tab clicked on stays as it was; a private message says the Dates
  # tab could not be shown, or this tab refreshed, and what may fix it.
  for {action, drawing} <- [{"show_dates_tab", :open}, {"refresh_dates_tab", :refresh}],
      {label, arrangement, reason} <- [
        {"the server is unavailable", :server_unavailable, :unavailable},
        {"the poll cannot be read", :poll_unavailable, :unavailable},
        {"the server refuses", :server_rejects, :rejected},
        {"the Person could not be resolved", :person_unresolved, :unavailable},
        {"resolving the Person crashed", :resolution_crashed, :crashed},
        {"reading the poll crashes", :read_crashes, :crashed}
      ] do
    test "#{action} leaves the tab as it is, says so privately and ends refused when #{label}" do
      interaction = button_interaction("#{unquote(action)}:#{@event_id}")
      expected_content = DatesTab.not_drawn(unquote(drawing), unquote(reason))
      test_pid = self()

      arrange(unquote(arrangement))

      expect(Bot.DiscordApiMock, :edit_interaction_response, 0, fn _interaction, _edit ->
        {:ok, %{}}
      end)

      expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
        send(test_pid, {:followed_up, message})
        {:ok, %{}}
      end)

      {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert_received {:followed_up, %{content: ^expected_content, flags: 64}}
      refute log =~ "bad port"
      assert ended == {:refused, unquote(reason)}
    end
  end

  test "logs that Discord refused the edit and ends the click with its answer failed" do
    interaction = button_interaction("refresh_dates_tab:#{@event_id}")

    stub(Bot.ServerMock, :get_event, fn @event_id, @person_id ->
      {:ok, %{picking() | date_poll: poll()}}
    end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
      {:error, %{status_code: 404}}
    end)

    {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert log =~ "Could not draw the dates tab of the button interaction"
    assert ended == {:answer_failed, :done}
  end

  defp arrange(:server_unavailable),
    do: stub(Bot.ServerMock, :get_event, fn _event_id, _person_id -> {:error, :unavailable} end)

  defp arrange(:server_rejects),
    do: stub(Bot.ServerMock, :get_event, fn _event_id, _person_id -> {:error, :rejected} end)

  defp arrange(:poll_unavailable) do
    stub(Bot.ServerMock, :get_event, fn _event_id, _person_id ->
      {:ok, %{picking() | status: "scheduled"}}
    end)

    stub(Bot.ServerMock, :get_date_poll, fn _event_id, _person_id -> {:error, :unavailable} end)
  end

  defp arrange(:read_crashes),
    do:
      stub(Bot.ServerMock, :get_event, fn _event_id, _person_id ->
        raise ArgumentError, "bad port"
      end)

  defp arrange(:person_unresolved),
    do: stub(Bot.ServerMock, :resolve_person, fn _member -> {:error, :timeout} end)

  defp arrange(:resolution_crashed),
    do: stub(Bot.ServerMock, :resolve_person, fn _member -> raise ArgumentError, "bad port" end)

  defp picking do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "Bring something to share.",
      status: "picking_a_date",
      mode: :call_for_interest,
      schedule: nil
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
