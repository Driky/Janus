defmodule Bot.Discord.Infrastructure.KeepEventButtonTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Infrastructure.ButtonRouter

  setup :set_mox_private
  setup :verify_on_exit!

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"

  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub_guild_without_admin_rights()
  end

  # Keep it sits on the private confirmation a click on Cancel event
  # answered: the click turns that message, in place (interaction response
  # type 7), into a line saying nothing changed, with no button left, and
  # the server is asked nothing.
  test "answers Keep it by turning the confirmation into a line that nothing changed, and ends done" do
    interaction = button_interaction("keep_event:#{@event_id}")

    expected_response = %{
      type: 7,
      data: %{content: "Nothing changed: the event is not cancelled.", components: []}
    }

    test_pid = self()

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:answered, response})
      {:ok}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:answered, ^expected_response}
    assert ended == :done
  end
end
