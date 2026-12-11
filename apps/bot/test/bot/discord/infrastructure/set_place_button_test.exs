defmodule Bot.Discord.Infrastructure.SetPlaceButtonTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Infrastructure.ButtonRouter

  setup :set_mox_private
  setup :verify_on_exit!

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"

  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub_guild_without_admin_rights()
  end

  # Discord opens a form only as the click's first answer (interaction
  # response type 9). It reads nothing first: the setup card it sits on
  # shows the place, and the server checks the submission.
  test "opens the Set place form tied to the event, with one optional Place field, and ends the click done" do
    interaction = button_interaction("set_place:#{@event_id}")
    test_pid = self()

    expected_input = %{
      type: 4,
      custom_id: "place",
      label: "Place",
      style: 1,
      required: false,
      min_length: 0,
      max_length: 1024,
      placeholder: "Where it takes place. Leave it empty to clear the place."
    }

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:answered, response})
      {:ok}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:answered,
                     %{
                       type: 9,
                       data: %{
                         custom_id: "set_place:" <> @event_id,
                         title: "Set place",
                         components: [%{type: 1, components: [input]}]
                       }
                     }}

    assert {input, ended} == {expected_input, :done}
  end
end
