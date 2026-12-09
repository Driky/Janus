defmodule Bot.Discord.Infrastructure.InteractionLogTest do
  # Not async: a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import ExUnit.CaptureLog
  import Mox

  alias Bot.Discord.Infrastructure.Consumer
  alias Nostrum.Struct.WSState

  setup :set_mox_private
  setup :verify_on_exit!

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"

  # Every interaction resolves the acting member's Person, in a guild where
  # they hold no admin rights, and its answers reach Discord; each test
  # changes what it is about.
  setup do
    stub_guild_without_admin_rights()
    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)
    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _ -> {:ok, %{}} end)
    stub(Bot.ServerMock, :ping, fn -> {:ok, "pong"} end)

    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    :ok
  end

  test "logs one info line naming a command, its member, its Discord server and how it ended" do
    interaction = command_interaction("ping")

    expected_line =
      ~r/\[info\] Interaction 1300000000000000004 \(command "ping"\) by member 80351110224678912 in Discord server 1100000000000000001 ended in \d+ ms: done\.\n/

    log = handle_logging(interaction)

    assert log =~ expected_line
  end

  test "logs one info line naming a click, its button's custom ID, its member, its Discord server and how it ended" do
    interaction = button_interaction("ping")

    expected_line =
      ~r/\[info\] Interaction 1300000000000000002 \(button, custom ID "ping"\) by member 80351110224678912 in Discord server 1100000000000000001 ended in \d+ ms: done\.\n/

    log = handle_logging(interaction)

    assert log =~ expected_line
  end

  defp handle_logging(interaction) do
    capture_log([level: :info], fn ->
      Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
    end)
  end
end
