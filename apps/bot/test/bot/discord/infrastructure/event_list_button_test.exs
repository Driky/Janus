defmodule Bot.Discord.Infrastructure.EventListButtonTest do
  # Not async: with_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Domain.EventList
  alias Bot.Discord.Domain.EventListEntry
  alias Bot.Discord.Domain.EventListPage
  alias Bot.Discord.Infrastructure.ButtonRouter
  alias Bot.Discord.Infrastructure.EventListMessage

  setup :set_mox_private
  setup :verify_on_exit!

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @discord_server_id "1100000000000000001"

  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response -> {:ok} end)

    stub_guild_without_admin_rights()
  end

  # The list is a snapshot: Older reads, at click time, the page of the
  # events drafted right before the oldest event of the page it sat
  # under, and redraws the list in place (a deferred update, type 6).
  test "Older reads the page of the events drafted before the event it carries and redraws the list in place" do
    interaction = button_interaction("#{EventList.older_action()}:#{@event_id}")
    page = page([entry()])
    expected_acknowledgement = %{type: 6}
    expected_edit = page |> EventList.card(:paged) |> EventListMessage.edit()
    test_pid = self()

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:acknowledged, response})
      {:ok}
    end)

    expect(Bot.ServerMock, :list_events, fn server_id, person_id, which ->
      send(test_pid, {:read, server_id, person_id, which})
      {:ok, page}
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:acknowledged, ^expected_acknowledgement}
    assert_received {:read, @discord_server_id, @person_id, {:older_than, @event_id}}
    assert_received {:edited, ^expected_edit}
    assert ended == :done
  end

  # Newer carries the newest event of the page it sat under.
  test "Newer reads the page of the events drafted after the event it carries and redraws the list in place" do
    interaction = button_interaction("#{EventList.newer_action()}:#{@event_id}")
    page = page([entry()])
    expected_edit = page |> EventList.card(:paged) |> EventListMessage.edit()
    test_pid = self()

    expect(Bot.ServerMock, :list_events, fn server_id, person_id, which ->
      send(test_pid, {:read, server_id, person_id, which})
      {:ok, page}
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:read, @discord_server_id, @person_id, {:newer_than, @event_id}}
    assert_received {:edited, ^expected_edit}
    assert ended == :done
  end

  # Refresh is tied to no event: it shows the first page again, as
  # /events shows it, an empty one included.
  test "Refresh reads the first page again and redraws the list in place" do
    interaction = button_interaction(EventList.refresh_action())
    page = %EventListPage{entries: [], has_older: false, has_newer: false}
    expected_edit = page |> EventList.card(:first) |> EventListMessage.edit()
    test_pid = self()

    expect(Bot.ServerMock, :list_events, fn server_id, person_id, which ->
      send(test_pid, {:read, server_id, person_id, which})
      {:ok, page}
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:read, @discord_server_id, @person_id, :first}
    assert_received {:edited, ^expected_edit}
    assert ended == :done
  end

  # The list stays as it was, still true as of its last draw, and a
  # private message beside it says why it did not change.
  for {label, arrange, reason} <- [
        {"the server cannot be reached", :server_unavailable, :unavailable},
        {"the server refuses", :server_rejects, :rejected},
        {"the Person cannot be resolved", :person_unresolved, :unavailable},
        {"resolving the Person crashed", :resolution_crashed, :crashed}
      ] do
    test "leaves the list as it was and says privately why, ending refused, when #{label}" do
      interaction = button_interaction("#{EventList.older_action()}:#{@event_id}")
      reason = unquote(reason)
      expected_message = %{content: EventList.not_redrawn(reason), flags: 64}
      test_pid = self()

      arrange(unquote(arrange))
      expect(Bot.DiscordApiMock, :edit_interaction_response, 0, fn _interaction, _ -> :unused end)

      expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
        send(test_pid, {:followed_up, message})
        {:ok, %{}}
      end)

      {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert_received {:followed_up, ^expected_message}
      assert ended == {:refused, reason}
    end
  end

  # A bug in the bot leaves the list as it was too, and is logged without
  # the arguments its stack frames carry.
  test "leaves the list as it was, says privately why, logs the crash and ends refused as crashed, when reading the page crashes" do
    interaction = button_interaction(EventList.refresh_action())
    expected_message = %{content: EventList.not_redrawn(:crashed), flags: 64}

    expected_line =
      "[error] Redrawing the event list of the button interaction 1300000000000000002 crashed: "

    test_pid = self()

    stub(Bot.ServerMock, :list_events, fn _server_id, _person_id, _page ->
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

  # Discord refuses the edit of a message gone since; a call that exits
  # may still have landed.
  for {label, edited, expected_line, expected_ending} <- [
        {"Discord refuses", {:error, :unknown_message},
         "[error] Could not redraw the event list of the button interaction " <>
           "1300000000000000002: ", {:answer_failed, :done}},
        {"crashes", :exit,
         "[error] The call to Discord that redraws the event list of the button interaction " <>
           "1300000000000000002 crashed, so whether Discord got it is unknown: ** (exit) time out",
         {:answer_unknown, :done}}
      ] do
    test "logs a redraw whose call #{label}, and ends with its answer failed or unknown" do
      interaction = button_interaction(EventList.refresh_action())
      edited = unquote(Macro.escape(edited))
      expected_line = unquote(expected_line)
      expected_ending = unquote(expected_ending)

      stub(Bot.ServerMock, :list_events, fn _server_id, _person_id, :first ->
        {:ok, page([entry()])}
      end)

      stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
        discord_answer(edited)
      end)

      {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert {log =~ expected_line, ended} == {true, expected_ending}
    end
  end

  for {label, followed_up, expected_line, expected_ending} <- [
        {"Discord refuses", {:error, :token_expired},
         "[error] Could not say that the event list of the button interaction " <>
           "1300000000000000002 was not updated: ", {:answer_failed, {:refused, :unavailable}}},
        {"crashes", :exit,
         "[error] The call to Discord that says the event list of the button interaction " <>
           "1300000000000000002 was not updated crashed, so whether Discord got it is " <>
           "unknown: ** (exit) time out", {:answer_unknown, {:refused, :unavailable}}}
      ] do
    test "logs a notice that the list was not updated whose call #{label}, and ends with its answer failed or unknown" do
      interaction = button_interaction(EventList.refresh_action())
      followed_up = unquote(Macro.escape(followed_up))
      expected_line = unquote(expected_line)
      expected_ending = unquote(Macro.escape(expected_ending))

      arrange(:server_unavailable)

      stub(Bot.DiscordApiMock, :create_followup_message, fn _interaction, _message ->
        discord_answer(followed_up)
      end)

      {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert {log =~ expected_line, ended} == {true, expected_ending}
    end
  end

  defp discord_answer(:exit), do: exit(:timeout)
  defp discord_answer(answer), do: answer

  defp arrange(:server_unavailable),
    do:
      stub(Bot.ServerMock, :list_events, fn _server_id, _person_id, _page ->
        {:error, :unavailable}
      end)

  defp arrange(:server_rejects),
    do:
      stub(Bot.ServerMock, :list_events, fn _server_id, _person_id, _page ->
        {:error, :rejected}
      end)

  defp arrange(:person_unresolved),
    do: stub(Bot.ServerMock, :resolve_person, fn _member -> {:error, :timeout} end)

  defp arrange(:resolution_crashed),
    do: stub(Bot.ServerMock, :resolve_person, fn _member -> raise ArgumentError, "bad port" end)

  defp page(entries), do: %EventListPage{entries: entries, has_older: true, has_newer: true}

  defp entry do
    %EventListEntry{
      event_id: "0193f1a2-7b3c-7def-8123-456789abcde0",
      title: "Picnic by the lake",
      status: "scheduled",
      mode: :fixed_date,
      schedule: nil,
      participation_status: nil
    }
  end
end
