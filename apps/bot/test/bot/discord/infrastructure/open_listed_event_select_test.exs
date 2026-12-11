defmodule Bot.Discord.Infrastructure.OpenListedEventSelectTest do
  # Not async: with_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.OverviewTab
  alias Bot.Discord.Domain.PersonalEventView
  alias Bot.Discord.Infrastructure.Consumer
  alias Bot.Discord.Infrastructure.OverviewTabMessage
  alias Nostrum.Struct.WSState

  setup :set_mox_private
  setup :verify_on_exit!

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @discord_server_id "1100000000000000001"
  @custom_id "open_listed_event"

  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub_guild_without_admin_rights()
  end

  # The list stays as it is: the view opens in a new private reply, as
  # Details and /event view open it, its Refresh included.
  test "opens the picker's personal event view of the event picked, privately, on its Overview tab, and ends done" do
    interaction = select_interaction(@custom_id, [@event_id])
    view = view(@discord_server_id)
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

    {ended, _log} =
      with_interaction_log(fn ->
        Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
      end)

    assert_received {:acknowledged, ^expected_acknowledgement}
    assert_received {:read_for, @person_id}
    assert_received {:edited, ^expected_edit}
    assert ended == :done
  end

  # The bot posts each option with an event's ID as its value, but
  # Discord hands back whatever the pick carries, so anything else is
  # answered as an event no longer there, without asking the server.
  test "answers privately that the event is no longer available, and ends refused, for a value that is no event ID, without asking the server" do
    interaction = select_interaction(@custom_id, ["Picnic by the lake"])
    expected_edit = %{content: OverviewTab.no_longer_available()}
    test_pid = self()

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)
    expect(Bot.ServerMock, :get_personal_event_view, 0, fn _event_id, _person_id -> :unused end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} =
      with_interaction_log(fn ->
        Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
      end)

    assert_received {:edited, ^expected_edit}
    assert ended == {:refused, :not_found}
  end

  # The list holds the events of the Discord server it was run in, so an
  # event of another is no event it listed.
  test "answers privately that the event is no longer available, and ends refused, for an event of another Discord server" do
    other_discord_server_id = "1100000000000000099"
    interaction = select_interaction(@custom_id, [@event_id])
    expected_edit = %{content: OverviewTab.no_longer_available()}
    test_pid = self()

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)

    stub(Bot.ServerMock, :get_personal_event_view, fn @event_id, @person_id ->
      {:ok, view(other_discord_server_id)}
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} =
      with_interaction_log(fn ->
        Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
      end)

    assert_received {:edited, ^expected_edit}
    assert ended == {:refused, :not_found}
  end

  # The list is a snapshot: by the pick, the server may find no event
  # the member may see, or fail, as for Details.
  for {label, read, expected_content, expected_ending} <- [
        {"no event the member may see", {:error, :not_found},
         "This event is no longer available.", {:refused, :not_found}},
        {"a server that cannot be reached", {:error, :unavailable},
         "Could not show this event: the server could not be reached or failed. " <>
           "Try again in a moment.", {:refused, :unavailable}},
        {"a server that refuses", {:error, :rejected},
         "Could not show this event: the server refused. Ask whoever runs the bot, " <>
           "whose log says why.", {:refused, :rejected}}
      ] do
    test "answers privately as Details does for #{label}" do
      interaction = select_interaction(@custom_id, [@event_id])
      read = unquote(Macro.escape(read))
      expected_edit = %{content: unquote(expected_content)}
      expected_ending = unquote(Macro.escape(expected_ending))
      test_pid = self()

      stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)
      stub(Bot.ServerMock, :get_personal_event_view, fn @event_id, @person_id -> read end)

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
        send(test_pid, {:edited, edit})
        {:ok, %{}}
      end)

      {ended, _log} =
        with_interaction_log(fn ->
          Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
        end)

      assert_received {:edited, ^expected_edit}
      assert ended == expected_ending
    end
  end

  defp view(discord_server_id) do
    %PersonalEventView{
      event: %Event{
        event_id: @event_id,
        discord_server_id: discord_server_id,
        title: "Picnic by the lake",
        description: "",
        status: "scheduled",
        mode: :fixed_date,
        schedule: nil
      },
      participation_status: nil,
      roster: []
    }
  end
end
