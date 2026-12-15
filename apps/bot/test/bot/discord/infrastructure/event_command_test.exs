defmodule Bot.Discord.Infrastructure.EventCommandTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Domain.DraftEventReply
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventChoice
  alias Bot.Discord.Domain.EventListEntry
  alias Bot.Discord.Domain.OverviewTab
  alias Bot.Discord.Domain.PersonalEventView
  alias Bot.Discord.Domain.StartHere
  alias Bot.Discord.Infrastructure.ButtonRouter
  alias Bot.Discord.Infrastructure.Consumer
  alias Bot.Discord.Infrastructure.OverviewTabMessage
  alias Nostrum.Struct.WSState

  setup :set_mox_private
  setup :verify_on_exit!

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @other_event_id "0193f1a2-7b3c-7def-8123-456789abcde0"
  @discord_server_id "1100000000000000001"

  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub_guild_without_admin_rights()
  end

  # /event new lets an organizer draft an event from any channel, with the
  # answer of the Start here post's New event button: the same choice of
  # mode, whose buttons open the same forms, so a submission is drafted
  # alike, whatever the server answers when asked for its defaults.
  for {label, server_behavior} <- [
        {"suggests a zone", :suggests_a_zone},
        {"suggests none", :suggests_none},
        {"cannot be asked", :times_out},
        {"crashes", :crashes}
      ] do
    test "/event new answers with the same choice of mode as the New event button when the server #{label}, and ends done" do
      command = subcommand_interaction("event", "new")
      click = button_interaction(StartHere.new_event_action())
      test_pid = self()

      stub(Bot.ServerMock, :new_event_defaults, fn _user_id, _server_id ->
        defaults(unquote(server_behavior))
      end)

      stub(Bot.DiscordApiMock, :create_interaction_response, fn interaction, response ->
        send(test_pid, {:answered, interaction.id, response})
        {:ok}
      end)

      {ended, _log} =
        with_interaction_log(fn ->
          Consumer.handle_event({:INTERACTION_CREATE, command, %WSState{}})
        end)

      capture_interaction_log(fn -> ButtonRouter.route(click) end)

      command_id = command.id
      click_id = click.id
      assert_received {:answered, ^click_id, button_answer}
      assert_received {:answered, ^command_id, command_answer}
      assert command_answer == button_answer
      assert ended == :done
    end
  end

  # The server drafts nothing in a Discord server with no forum channel,
  # so the member is told who must run /setup there rather than offered a
  # form they would fill in for nothing.
  test "/event new answers privately that a Discord server admin must run /setup first when the Discord server has no forum channel, and ends refused" do
    command = subcommand_interaction("event", "new")
    expected_answer = %{type: 4, data: %{content: DraftEventReply.no_forum_channel(), flags: 64}}
    expected_ending = {:refused, :no_forum_channel}
    test_pid = self()

    stub(Bot.ServerMock, :new_event_defaults, fn _user_id, _server_id ->
      {:ok, %{time_zone: "Europe/Paris", forum_channel?: false}}
    end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:answered, response})
      {:ok}
    end)

    {ended, _log} =
      with_interaction_log(fn ->
        Consumer.handle_event({:INTERACTION_CREATE, command, %WSState{}})
      end)

    assert_received {:answered, ^expected_answer}
    assert ended == expected_ending
  end

  # The member picked a suggestion, whose value is the event's ID, so the
  # view opens as Details opens it, privately, its Refresh included.
  test "/event view shows the member their personal event view of the event they picked, privately, on its Overview tab, and ends done" do
    interaction = subcommand_interaction("event", "view", [{"name", @event_id}])
    view = view(@event_id, @discord_server_id)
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

  # The value is whatever the member sent: an event of another Discord
  # server, which they may see as anyone sees a published event, is not
  # one this Discord server's command opens.
  test "/event view answers privately that no event matches the name here, and ends refused, for an event of another Discord server" do
    other_discord_server_id = "1100000000000000099"
    interaction = subcommand_interaction("event", "view", [{"name", @event_id}])
    expected_edit = %{content: EventChoice.no_such_event()}
    test_pid = self()

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response -> {:ok} end)

    stub(Bot.ServerMock, :get_personal_event_view, fn @event_id, @person_id ->
      {:ok, view(@event_id, other_discord_server_id)}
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
    assert ended == {:refused, :no_such_event}
  end

  # A member who sends the command without picking a suggestion sends
  # what they typed, which names no event: the server is not asked.
  test "/event view answers privately that no event matches the name here, and ends refused, for a name that is no event ID, without asking the server" do
    typed = "Board games"
    interaction = subcommand_interaction("event", "view", [{"name", typed}])
    expected_edit = %{content: EventChoice.no_such_event()}
    test_pid = self()

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response -> {:ok} end)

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
    assert ended == {:refused, :no_such_event}
  end

  # The event was deleted, or is a draft the member may not see, which the
  # server does not tell apart.
  test "/event view answers privately that no event matches the name here, and ends refused, when the server finds no event the member may see" do
    interaction = subcommand_interaction("event", "view", [{"name", @event_id}])
    expected_edit = %{content: EventChoice.no_such_event()}
    test_pid = self()

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response -> {:ok} end)

    stub(Bot.ServerMock, :get_personal_event_view, fn @event_id, @person_id ->
      {:error, :not_found}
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
    assert ended == {:refused, :no_such_event}
  end

  # The view only reads, so the member may run the command again: the
  # reply says what may fix it, as Details does.
  for {label, arrangement, reason} <- [
        {"the server is unavailable", :server_unavailable, :unavailable},
        {"the server refuses", :server_rejects, :rejected},
        {"the Person could not be resolved", :person_unresolved, :unavailable},
        {"resolving the Person crashed", :resolution_crashed, :crashed},
        {"reading the view crashed", :reading_crashed, :crashed}
      ] do
    test "/event view answers privately that it could not show the event, and ends refused, when #{label}" do
      interaction = subcommand_interaction("event", "view", [{"name", @event_id}])
      reason = unquote(reason)
      expected_edit = %{content: OverviewTab.not_shown(reason)}
      test_pid = self()

      stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response ->
        {:ok}
      end)

      arrange(unquote(arrangement))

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

  defp arrange(:server_unavailable),
    do:
      stub(Bot.ServerMock, :get_personal_event_view, fn _id, _person -> {:error, :unavailable} end)

  defp arrange(:server_rejects),
    do: stub(Bot.ServerMock, :get_personal_event_view, fn _id, _person -> {:error, :rejected} end)

  defp arrange(:person_unresolved),
    do: stub(Bot.ServerMock, :resolve_person, fn _member -> {:error, :unavailable} end)

  defp arrange(:resolution_crashed),
    do: stub(Bot.ServerMock, :resolve_person, fn _member -> raise ArgumentError, "bad port" end)

  defp arrange(:reading_crashed),
    do:
      stub(Bot.ServerMock, :get_personal_event_view, fn _id, _person ->
        raise ArgumentError, "bad port"
      end)

  # Discord sends an autocomplete on each keystroke, and shows the
  # choices its one response gives: an event's title and date, sending its
  # ID once picked.
  test "/event view suggests, as the member types a name, the events of the Discord server the server finds by it, and ends done" do
    typed = "games"
    interaction = autocomplete_interaction("event", "view", "name", typed)
    entries = [entry(@event_id, "Board games night"), entry(@other_event_id, "Board games")]

    expected_answer = %{
      type: 8,
      data: %{choices: Enum.map(entries, &EventChoice.choice/1)}
    }

    test_pid = self()

    expect(Bot.ServerMock, :find_events_by_name, fn user_id, server_id, name ->
      send(test_pid, {:found_for, user_id, server_id, name})
      {:ok, entries}
    end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:answered, response})
      {:ok}
    end)

    {ended, _log} =
      with_interaction_log(fn ->
        Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
      end)

    assert_received {:found_for, "80351110224678912", @discord_server_id, ^typed}
    assert_received {:answered, ^expected_answer}
    assert ended == :done
  end

  # Discord takes the suggestions within its 3 seconds, as the
  # autocomplete's one response, so a read that fails is answered with no
  # choice rather than none at all, which Discord shows as an error. The
  # server client logged why, without the name.
  for reason <- [:unavailable, :rejected] do
    test "/event view suggests no event, and ends refused, when the server's read ends #{reason}" do
      reason = unquote(reason)
      interaction = autocomplete_interaction("event", "view", "name", "games")
      expected_answer = %{type: 8, data: %{choices: []}}
      test_pid = self()

      stub(Bot.ServerMock, :find_events_by_name, fn _user_id, _server_id, _name ->
        {:error, reason}
      end)

      stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
        send(test_pid, {:answered, response})
        {:ok}
      end)

      {ended, _log} =
        with_interaction_log(fn ->
          Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
        end)

      assert_received {:answered, ^expected_answer}
      assert ended == {:refused, reason}
    end
  end

  # A bug in the bot is logged without the arguments its stack frames
  # carry, which hold what the member typed, and the member still gets
  # the autocomplete's one response.
  test "/event view suggests no event, logs the crash without what the member typed, and ends refused as crashed, when reading crashes" do
    typed = "Picnic at Ada's place"
    interaction = autocomplete_interaction("event", "view", "name", typed)
    expected_answer = %{type: 8, data: %{choices: []}}

    expected_line =
      "[error] Suggesting the events of the autocomplete interaction 1300000000000000008 by " <>
        "name crashed: "

    test_pid = self()

    stub(Bot.ServerMock, :find_events_by_name, fn _user_id, _server_id, name ->
      raise ArgumentError, "bad port for " <> name
    end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:answered, response})
      {:ok}
    end)

    {ended, log} =
      with_interaction_log(fn ->
        Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
      end)

    assert_received {:answered, ^expected_answer}
    assert {log =~ expected_line, log =~ typed} == {true, false}
    assert ended == {:refused, :crashed}
  end

  defp entry(event_id, title) do
    %EventListEntry{
      event_id: event_id,
      title: title,
      status: "scheduled",
      mode: :fixed_date,
      schedule: nil,
      participation_status: nil
    }
  end

  # A view of an event of the Discord server `discord_server_id`, as the
  # server gives it to the member, who has no participation in it.
  defp view(event_id, discord_server_id) do
    %PersonalEventView{
      person_id: @person_id,
      event: %Event{
        event_id: event_id,
        title: "Board games night",
        description: "",
        status: "scheduled",
        mode: :fixed_date,
        schedule: nil,
        discord_server_id: discord_server_id
      },
      participation_status: nil,
      roster: []
    }
  end

  defp defaults(:suggests_a_zone),
    do: {:ok, %{time_zone: "America/New_York", forum_channel?: true}}

  defp defaults(:suggests_none), do: {:ok, %{time_zone: nil, forum_channel?: true}}
  defp defaults(:times_out), do: {:error, :timeout}
  defp defaults(:crashes), do: raise(ArgumentError, "bad port")
end
