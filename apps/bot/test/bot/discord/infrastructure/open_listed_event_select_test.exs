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

    # The list drawn again after each pick; the tests of that redraw
    # expect it.
    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit -> {:ok, %{}} end)

    stub_guild_without_admin_rights()
  end

  # The pick is acknowledged as an update of the list, which it does not
  # replace: the view opens in a private follow-up, as Details and /event
  # view show it, its Refresh included.
  test "opens the picker's personal event view of the event picked, privately, on its Overview tab, and ends done" do
    interaction = select_interaction(@custom_id, [@event_id])
    view = view(@discord_server_id)
    expected_acknowledgement = %{type: 6}

    expected_follow_up =
      view |> OverviewTab.card() |> OverviewTabMessage.edit() |> Map.put(:flags, 64)

    test_pid = self()

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:acknowledged, response})
      {:ok}
    end)

    expect(Bot.ServerMock, :get_personal_event_view, fn @event_id, person_id ->
      send(test_pid, {:read_for, person_id})
      {:ok, view}
    end)

    expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
      send(test_pid, {:followed_up, message})
      {:ok, %{}}
    end)

    {ended, _log} =
      with_interaction_log(fn ->
        Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
      end)

    assert_received {:acknowledged, ^expected_acknowledgement}
    assert_received {:read_for, @person_id}
    assert_received {:followed_up, ^expected_follow_up}
    assert ended == :done
  end

  # The bot posts each option with an event's ID as its value, but
  # Discord hands back whatever the pick carries, so anything else is
  # answered as an event no longer there, without asking the server.
  test "answers privately that the event is no longer available, and ends refused, for a value that is no event ID, without asking the server" do
    interaction = select_interaction(@custom_id, ["Picnic by the lake"])
    expected_follow_up = %{content: OverviewTab.no_longer_available(), flags: 64}
    test_pid = self()

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)
    expect(Bot.ServerMock, :get_personal_event_view, 0, fn _event_id, _person_id -> :unused end)

    expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
      send(test_pid, {:followed_up, message})
      {:ok, %{}}
    end)

    {ended, _log} =
      with_interaction_log(fn ->
        Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
      end)

    assert_received {:followed_up, ^expected_follow_up}
    assert ended == {:refused, :not_found}
  end

  # The list holds the events of the Discord server it was run in, so an
  # event of another is no event it listed.
  test "answers privately that the event is no longer available, and ends refused, for an event of another Discord server" do
    other_discord_server_id = "1100000000000000099"
    interaction = select_interaction(@custom_id, [@event_id])
    expected_follow_up = %{content: OverviewTab.no_longer_available(), flags: 64}
    test_pid = self()

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)

    stub(Bot.ServerMock, :get_personal_event_view, fn @event_id, @person_id ->
      {:ok, view(other_discord_server_id)}
    end)

    expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
      send(test_pid, {:followed_up, message})
      {:ok, %{}}
    end)

    {ended, _log} =
      with_interaction_log(fn ->
        Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
      end)

    assert_received {:followed_up, ^expected_follow_up}
    assert ended == {:refused, :not_found}
  end

  # The list is a snapshot: by the pick, the server may find no event
  # the member may see, or fail, answered as for Details, in a private
  # follow-up.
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
      expected_follow_up = %{content: unquote(expected_content), flags: 64}
      expected_ending = unquote(Macro.escape(expected_ending))
      test_pid = self()

      stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)
      stub(Bot.ServerMock, :get_personal_event_view, fn @event_id, @person_id -> read end)

      expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
        send(test_pid, {:followed_up, message})
        {:ok, %{}}
      end)

      {ended, _log} =
        with_interaction_log(fn ->
          Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
        end)

      assert_received {:followed_up, ^expected_follow_up}
      assert ended == expected_ending
    end
  end

  # Discord keeps the option picked shown in the dropdown, and sends no
  # interaction for the same option picked again, until the message is
  # edited: the list is drawn again as the pick handed it back, which the
  # server is not asked for, whatever the answer.
  for {label, values} <- [
        {"the view of the event picked", [@event_id]},
        {"the answer to a value that is no event ID", ["Picnic by the lake"]}
      ] do
    test "draws the list again as the pick handed it back after #{label}, so its dropdown shows no pick" do
      interaction = select_interaction(@custom_id, unquote(values))

      expected_reset = %{
        embeds: [
          %{
            type: "rich",
            title: "Events",
            fields: [%{name: "Picnic by the lake", value: "Scheduled", inline: false}]
          }
        ],
        components: [
          %{
            type: 1,
            components: [
              %{
                type: 3,
                custom_id: "open_listed_event",
                placeholder: "Open an event",
                min_values: 1,
                max_values: 1,
                options: [
                  %{
                    label: "Picnic by the lake",
                    value: "0193f1a2-7b3c-7def-8123-456789abcdef",
                    description: "Scheduled"
                  }
                ]
              }
            ]
          },
          %{
            type: 1,
            components: [
              %{type: 2, style: 2, label: "Refresh", custom_id: "refresh_event_list"}
            ]
          }
        ]
      }

      test_pid = self()

      stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)

      stub(Bot.ServerMock, :get_personal_event_view, fn @event_id, @person_id ->
        {:ok, view(@discord_server_id)}
      end)

      stub(Bot.DiscordApiMock, :create_followup_message, fn _interaction, _message -> {:ok} end)

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
        send(test_pid, {:edited, edit})
        {:ok, %{}}
      end)

      {_ended, _log} =
        with_interaction_log(fn ->
          Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
        end)

      assert_received {:edited, ^expected_reset}
    end
  end

  # The answer is sent by then, so a list Discord will not draw again
  # (a message deleted since) or whose call crashes leaves only the pick
  # shown: logged, without the value picked, and the pick still done.
  for {label, edited, expected_line} <- [
        {"Discord refuses", {:error, :unknown_message},
         "[error] Could not draw the event list of the dropdown interaction " <>
           "1300000000000000012 again to clear its pick: "},
        {"crashes", :exit,
         "[error] Drawing the event list of the dropdown interaction 1300000000000000012 " <>
           "again to clear its pick crashed, so whether Discord got it is unknown: " <>
           "** (exit) time out"}
      ] do
    test "logs a redraw of the list whose call #{label}, without the value picked, and ends done" do
      interaction = select_interaction(@custom_id, [@event_id])
      edited = unquote(Macro.escape(edited))
      expected_line = unquote(expected_line)
      expected_ending = :done

      stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)

      stub(Bot.ServerMock, :get_personal_event_view, fn @event_id, @person_id ->
        {:ok, view(@discord_server_id)}
      end)

      stub(Bot.DiscordApiMock, :create_followup_message, fn _interaction, _message -> {:ok} end)

      stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
        discord_answer(edited)
      end)

      {ended, log} =
        with_interaction_log(fn ->
          Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
        end)

      assert {log =~ expected_line, log =~ @event_id, ended} == {true, false, expected_ending}
    end
  end

  # Discord refuses a follow-up once the pick's token expired; a call
  # that exits may still have landed.
  for {label, followed_up, expected_line, expected_ending} <- [
        {"Discord refuses", {:error, :token_expired},
         "[error] Could not send the private follow-up of the dropdown interaction " <>
           "1300000000000000012 with the personal event view: ", {:answer_failed, :done}},
        {"crashes", :exit,
         "[error] The call to Discord that sends the private follow-up of the dropdown " <>
           "interaction 1300000000000000012 with the personal event view crashed, so whether " <>
           "Discord got it is unknown: ** (exit) time out", {:answer_unknown, :done}}
      ] do
    test "logs a view whose follow-up #{label}, without the value picked, and ends with its answer failed or unknown" do
      interaction = select_interaction(@custom_id, [@event_id])
      followed_up = unquote(Macro.escape(followed_up))
      expected_line = unquote(expected_line)
      expected_ending = unquote(Macro.escape(expected_ending))

      stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)

      stub(Bot.ServerMock, :get_personal_event_view, fn @event_id, @person_id ->
        {:ok, view(@discord_server_id)}
      end)

      stub(Bot.DiscordApiMock, :create_followup_message, fn _interaction, _message ->
        discord_answer(followed_up)
      end)

      {ended, log} =
        with_interaction_log(fn ->
          Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
        end)

      assert {log =~ expected_line, log =~ @event_id, ended} == {true, false, expected_ending}
    end
  end

  defp discord_answer(:exit), do: exit(:timeout)
  defp discord_answer(answer), do: answer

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
