defmodule Bot.Discord.Infrastructure.EventsCommandTest do
  # Not async: with_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Domain.EventList
  alias Bot.Discord.Domain.EventListEntry
  alias Bot.Discord.Domain.EventListPage
  alias Bot.Discord.Infrastructure.Consumer
  alias Bot.Discord.Infrastructure.EventListMessage
  alias Nostrum.Struct.WSState

  setup :set_mox_private
  setup :verify_on_exit!

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @discord_server_id "1100000000000000001"

  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub_guild_without_admin_rights()
  end

  test "/events shows the member, privately, the first page of the Discord server's events as they may see them, and ends done" do
    interaction = command_interaction("events")
    page = page([entry()])
    expected_acknowledgement = %{type: 5, data: %{flags: 64}}
    expected_edit = page |> EventList.card(:first) |> EventListMessage.edit()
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

    {ended, _log} =
      with_interaction_log(fn ->
        Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
      end)

    assert_received {:acknowledged, ^expected_acknowledgement}
    assert_received {:read, @discord_server_id, @person_id, :first}
    assert_received {:edited, ^expected_edit}
    assert ended == :done
  end

  for reason <- [:unavailable, :rejected] do
    test "/events answers privately that the events could not be shown, and ends refused, when the server's read fails as #{reason}" do
      reason = unquote(reason)
      interaction = command_interaction("events")
      expected_edit = %{content: EventList.not_shown(reason)}
      test_pid = self()

      stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)

      stub(Bot.ServerMock, :list_events, fn _server_id, _person_id, :first -> {:error, reason} end)

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
        send(test_pid, {:edited, edit})
        {:ok, %{}}
      end)

      {ended, _log} =
        with_interaction_log(fn ->
          Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
        end)

      assert_received {:edited, ^expected_edit}
      assert ended == {:refused, reason}
    end
  end

  # The server client and ActingPerson log why the Person is not
  # resolved; a crash of the resolution is the bot's own.
  for {label, resolution, reason} <- [
        {"the server cannot resolve the Person", {:error, :unavailable}, :unavailable},
        {"resolving the Person crashes", :crash, :crashed}
      ] do
    test "/events answers privately that the events could not be shown, and ends refused, when #{label}" do
      reason = unquote(reason)
      resolution = unquote(resolution)
      interaction = command_interaction("events")
      expected_edit = %{content: EventList.not_shown(reason)}
      test_pid = self()

      stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)
      stub(Bot.ServerMock, :resolve_person, fn _member -> resolved(resolution) end)
      expect(Bot.ServerMock, :list_events, 0, fn _server_id, _person_id, _page -> :unused end)

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
        send(test_pid, {:edited, edit})
        {:ok, %{}}
      end)

      {ended, _log} =
        with_interaction_log(fn ->
          Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
        end)

      assert_received {:edited, ^expected_edit}
      assert ended == {:refused, reason}
    end
  end

  # A bug in the bot is logged without the arguments its stack frames
  # carry, and the member still gets an answer.
  test "/events answers privately that the events could not be shown, logs the crash and ends refused as crashed, when reading crashes" do
    interaction = command_interaction("events")
    expected_edit = %{content: EventList.not_shown(:crashed)}

    expected_line =
      "[error] Showing the event list of the /events interaction 1300000000000000004 crashed: "

    test_pid = self()

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)

    stub(Bot.ServerMock, :list_events, fn _server_id, _person_id, _page ->
      raise ArgumentError, "bad port"
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, log} =
      with_interaction_log(fn ->
        Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
      end)

    assert_received {:edited, ^expected_edit}
    assert log =~ expected_line
    refute log =~ "bad port"
    assert ended == {:refused, :crashed}
  end

  # Discord refuses the edit once the interaction's token has expired, 15
  # minutes after the command; a call that exits may still have landed.
  for {label, edited, expected_line, expected_ending} <- [
        {"Discord refuses", {:error, :token_expired},
         "[error] Could not edit the private reply of the /events interaction " <>
           "1300000000000000004 with the event list: ", {:answer_failed, :done}},
        {"crashes", :exit,
         "[error] The call to Discord that edits the private reply of the /events interaction " <>
           "1300000000000000004 with the event list crashed, so whether Discord got it is " <>
           "unknown: ** (exit) time out", {:answer_unknown, :done}}
      ] do
    test "/events logs a reply whose call #{label}, and ends with its answer failed or unknown" do
      interaction = command_interaction("events")
      edited = unquote(Macro.escape(edited))
      expected_line = unquote(expected_line)
      expected_ending = unquote(expected_ending)

      stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)

      stub(Bot.ServerMock, :list_events, fn _server_id, _person_id, :first ->
        {:ok, page([entry()])}
      end)

      stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
        edit_answer(edited)
      end)

      {ended, log} =
        with_interaction_log(fn ->
          Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
        end)

      assert {log =~ expected_line, ended} == {true, expected_ending}
    end
  end

  defp edit_answer(:exit), do: exit(:timeout)
  defp edit_answer(refused), do: refused

  defp resolved(:crash), do: raise("the resolution crashed")
  defp resolved(failure), do: failure

  defp page(entries), do: %EventListPage{entries: entries, has_older: false, has_newer: false}

  defp entry do
    %EventListEntry{
      event_id: @event_id,
      title: "Picnic by the lake",
      status: "scheduled",
      mode: :fixed_date,
      schedule: nil,
      participation_status: nil
    }
  end
end
