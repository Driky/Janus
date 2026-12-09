defmodule Bot.Discord.Infrastructure.EventCommandTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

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
  # form the Start here post's New event button opens: the same fields,
  # the same custom ID, so its submission is drafted alike, and the same
  # time zone prefill, whatever the server answers when asked for it.
  for {label, server_behavior} <- [
        {"suggests a zone", :suggests_a_zone},
        {"suggests none", :suggests_none},
        {"cannot be asked", :times_out},
        {"crashes", :crashes}
      ] do
    test "/event new opens the same form as the New event button when the server #{label}, and ends done" do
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
      assert_received {:answered, ^click_id, button_form}
      assert_received {:answered, ^command_id, command_form}
      assert command_form == button_form
      assert ended == :done
    end
  end

  defp defaults(:suggests_a_zone),
    do: {:ok, %{time_zone: "America/New_York", forum_channel?: true}}

  defp defaults(:suggests_none), do: {:ok, %{time_zone: nil, forum_channel?: true}}
  defp defaults(:times_out), do: {:error, :timeout}
  defp defaults(:crashes), do: raise(ArgumentError, "bad port")
end
