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

  # A click may be the member's first interaction with the bot, so it
  # registers their Person, once Discord's 3 seconds no longer run.
  test "resolves the clicking member's Person after answering" do
    interaction = button_interaction("new_event")
    expected_calls = [:answered, :resolved]
    test_pid = self()

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response ->
      send(test_pid, :answered)
      {:ok}
    end)

    expect(Bot.ServerMock, :resolve_person, fn _member ->
      send(test_pid, :resolved)
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    capture_click_log(fn -> ButtonRouter.route(interaction) end)

    assert received_in_order(length(expected_calls)) == expected_calls
  end

  # The messages already in the test process's mailbox, oldest first.
  defp received_in_order(count) do
    for _message <- 1..count//1 do
      receive do
        message -> message
      after
        0 -> :nothing
      end
    end
  end
end
