defmodule Bot.Discord.Infrastructure.StartHereButtonsTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines, the router
  # tests' own deliberate crashes included, should they run at the same
  # time.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Bot.Test.Mailbox
  import Mox

  alias Bot.Discord.Domain.StartHere
  alias Bot.Discord.Infrastructure.ButtonRouter
  alias Nostrum.Error.ApiError

  setup :set_mox_private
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

  # The pinned post's My to-do list button goes out before the list
  # exists, so a click says so honestly, seen only by the member who
  # clicked (interaction response type 4, message flag EPHEMERAL), rather
  # than that the button no longer works.
  for {label, custom_id, expected_content} <- [
        {"My to-do list", StartHere.my_to_do_list_action(),
         "Your to-do list is not ready yet. It is coming in a next version of Janus."}
      ] do
    test "answers a #{label} click privately that it is not ready yet, and ends it refused as not ready" do
      interaction = button_interaction(unquote(custom_id))
      expected_response = %{type: 4, data: %{content: unquote(expected_content), flags: 64}}
      test_pid = self()

      expect(Bot.DiscordApiMock, :create_interaction_response, fn received, response ->
        send(test_pid, {:answered, received, response})
        {:ok}
      end)

      {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert_received {:answered, ^interaction, ^expected_response}
      assert ended == {:refused, :not_ready}
    end
  end

  # A click may be the member's first interaction with the bot, so it
  # registers their Person, once Discord's 3 seconds no longer run.
  test "resolves the clicking member's Person after answering" do
    interaction = button_interaction(StartHere.my_to_do_list_action())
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

    capture_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert received_in_order(length(expected_calls)) == expected_calls
  end

  # Discord refuses an answer that comes too late (10062 Unknown
  # interaction). No Person resolution is expected, as for a refused
  # acknowledgement of /ping, so one fails the test.
  test "logs a refused answer to a Start here button click as an error and goes no further" do
    interaction = button_interaction(StartHere.my_to_do_list_action())

    refusal = %ApiError{
      status_code: 404,
      response: %{code: 10_062, message: "Unknown interaction"}
    }

    expected_line =
      "[error] Could not acknowledge the button interaction 1300000000000000002 " <>
        "(action my_to_do_list): " <>
        inspect(refusal)

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ ->
      {:error, refusal}
    end)

    expect(Bot.ServerMock, :resolve_person, 0, fn _member -> :unexpected end)

    log = capture_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert log =~ expected_line
  end
end
