defmodule Bot.Discord.Infrastructure.EventCommandTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Domain.DraftEventReply
  alias Bot.Discord.Domain.StartHere
  alias Bot.Discord.Infrastructure.ButtonRouter
  alias Bot.Discord.Infrastructure.Consumer
  alias Nostrum.Struct.WSState

  setup :set_mox_private
  setup :verify_on_exit!

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"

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

  defp defaults(:suggests_a_zone),
    do: {:ok, %{time_zone: "America/New_York", forum_channel?: true}}

  defp defaults(:suggests_none), do: {:ok, %{time_zone: nil, forum_channel?: true}}
  defp defaults(:times_out), do: {:error, :timeout}
  defp defaults(:crashes), do: raise(ArgumentError, "bad port")
end
