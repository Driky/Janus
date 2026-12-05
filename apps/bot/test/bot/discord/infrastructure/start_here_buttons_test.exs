defmodule Bot.Discord.Infrastructure.StartHereButtonsTest do
  use ExUnit.Case, async: true

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Infrastructure.ButtonRouter

  setup :verify_on_exit!

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"

  # Every click resolves the acting member's Person; the tests about
  # something else find one already registered, for a member without
  # admin rights.
  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub_guild_without_admin_rights()
  end

  # The pinned post's buttons go out before what they open exists, so a
  # click says so honestly, seen only by the member who clicked
  # (interaction response type 4, message flag EPHEMERAL), rather than
  # that the button no longer works.
  for {label, custom_id, expected_content} <- [
        {"New event", "new_event",
         "Creating an event is not ready yet. It is coming in a next version of Janus."},
        {"My to-do list", "my_to_do_list",
         "Your to-do list is not ready yet. It is coming in a next version of Janus."}
      ] do
    test "answers a #{label} click privately that it is not ready yet" do
      interaction = button_interaction(unquote(custom_id))
      expected_response = %{type: 4, data: %{content: unquote(expected_content), flags: 64}}
      test_pid = self()

      expect(Bot.DiscordApiMock, :create_interaction_response, fn received, response ->
        send(test_pid, {:answered, received, response})
        {:ok}
      end)

      capture_click_log(fn -> ButtonRouter.route(interaction) end)

      assert_received {:answered, ^interaction, ^expected_response}
    end
  end
end
