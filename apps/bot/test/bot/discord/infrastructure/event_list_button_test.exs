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
