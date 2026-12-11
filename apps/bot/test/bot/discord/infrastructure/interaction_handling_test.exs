defmodule Bot.Discord.Infrastructure.InteractionHandlingTest do
  # Not async: some tests make a button handler crash on purpose, and the
  # tests that run a click through capture_interaction_log/1 fail on any
  # such crash they capture, from whichever process, as a log capture
  # takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import ExUnit.CaptureLog
  import Bot.Test.Mailbox
  import Mox

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DiscordMember
  alias Bot.Discord.Infrastructure.ButtonHandler
  alias Bot.Discord.Infrastructure.InteractionHandling
  alias Bot.Discord.Infrastructure.PingCommand
  alias Nostrum.Error.ApiError

  setup :set_mox_private
  setup :verify_on_exit!

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"

  # The command the tests run, named as /ping is.
  @command_name "ping"

  # Every interaction in a guild reads the acting member's admin rights
  # there; the tests find none.
  setup do
    stub_guild_without_admin_rights()
  end

  # Discord's 3 seconds run until the acknowledgement, and resolving the
  # Person can take the server's timeout, so the acknowledgement comes
  # first; the handler's work needs the member, so it comes last.
  test "acknowledges a command, then resolves the acting Person, then hands the handler the resolution" do
    interaction = command_interaction(@command_name)
    acknowledgement = %{type: 5, data: %{flags: 64}}

    expected_member = %DiscordMember{
      user_id: "80351110224678912",
      display_name: "Ada",
      server_id: "1100000000000000001"
    }

    expected_person = %{person_id: @person_id, created?: false, roles: []}

    expected_calls = [
      {:acknowledged, acknowledgement},
      {:resolved, expected_member},
      {:handled, {:resolved, expected_member, expected_person}}
    ]

    test_pid = self()

    stub(Bot.CommandHandlerMock, :acknowledgement, fn ^interaction ->
      {:answer_later, acknowledgement}
    end)

    expect(Bot.DiscordApiMock, :create_interaction_response, fn ^interaction, response ->
      send(test_pid, {:acknowledged, response})
      {:ok}
    end)

    expect(Bot.ServerMock, :resolve_person, fn member ->
      send(test_pid, {:resolved, member})
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    expect(Bot.CommandHandlerMock, :handle, fn ^interaction, resolution ->
      send(test_pid, {:handled, resolution})
      :ok
    end)

    InteractionHandling.run_command(Bot.CommandHandlerMock, interaction, @command_name)

    assert received_in_order(length(expected_calls)) == expected_calls
  end

  # The interaction ends as the handler's work says, which the consumer
  # logs.
  test "ends a command with the outcome the handler's work gives" do
    interaction = command_interaction(@command_name)
    outcome = {:refused, :start_passed}

    stub(Bot.CommandHandlerMock, :acknowledgement, fn _interaction ->
      {:answer_later, %{type: 5}}
    end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)

    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub(Bot.CommandHandlerMock, :handle, fn _interaction, _resolution -> outcome end)

    assert InteractionHandling.run_command(Bot.CommandHandlerMock, interaction, @command_name) ==
             outcome
  end

  # A form that opens, or a private message, can be the whole answer, and
  # how it went is known only when it is built. The Person is still
  # resolved, as for every interaction, but no work is left.
  test "ends a click whose acknowledgement is its whole answer as that answer says, after resolving the Person, without the handler's work" do
    interaction = button_interaction("ping")
    {:ok, button_id} = ButtonId.new("ping")
    answer = %{type: 4, data: %{content: "This button no longer works.", flags: 64}}
    outcome = {:refused, :not_found}
    test_pid = self()

    stub(Bot.ButtonHandlerMock, :acknowledgement, fn _interaction, _button_id ->
      {:answered, answer, outcome}
    end)

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:acknowledged, response})
      {:ok}
    end)

    expect(Bot.ServerMock, :resolve_person, fn _member ->
      send(test_pid, :resolved)
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    expect(Bot.ButtonHandlerMock, :handle, 0, fn _interaction, _button_id, _resolution ->
      :done
    end)

    assert InteractionHandling.run_button(Bot.ButtonHandlerMock, interaction, button_id) ==
             outcome

    assert_received {:acknowledged, ^answer}
    assert_received :resolved
  end

  # Discord sends an autocomplete on each keystroke and takes its choices
  # as the interaction's one response: they are its acknowledgement and
  # its whole answer. Resolving the Person on every keystroke would
  # register Persons and write to the server per key, and the command's
  # own submission resolves the Person anyway, so an autocomplete does
  # not.
  test "answers an autocomplete with the handler's choices as its one response and ends as the handler says, without resolving the acting Person or calling its work" do
    interaction = autocomplete_interaction("event", "view", "name", "games")
    answer = %{type: 8, data: %{choices: [%{name: "Board games · no date", value: "id"}]}}
    outcome = :done
    test_pid = self()

    stub(Bot.CommandHandlerMock, :autocomplete, fn ^interaction ->
      {:answered, answer, outcome}
    end)

    expect(Bot.DiscordApiMock, :create_interaction_response, fn ^interaction, response ->
      send(test_pid, {:answered, response})
      {:ok}
    end)

    expect(Bot.ServerMock, :resolve_person, 0, fn _member -> {:error, :unexpected} end)
    expect(Bot.CommandHandlerMock, :handle, 0, fn _interaction, _resolution -> :done end)

    ended = InteractionHandling.run_autocomplete(Bot.CommandHandlerMock, interaction, "event")

    assert ended == outcome
    assert_received {:answered, ^answer}
  end

  # Discord answers the acknowledgement with 204 and no body, but Nostrum
  # returns {:ok, body} for a 200, which Discord sends when asked for the
  # created response, so the command goes on the same way.
  test "goes on to handle a command when its acknowledgement comes back with a body" do
    interaction = command_interaction(@command_name)
    acknowledgement_body = %{"type" => 5}
    test_pid = self()

    stub(Bot.CommandHandlerMock, :acknowledgement, fn _interaction ->
      {:answer_later, %{type: 5}}
    end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ ->
      {:ok, acknowledgement_body}
    end)

    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    expect(Bot.CommandHandlerMock, :handle, fn ^interaction, _resolution ->
      send(test_pid, :handled)
      :ok
    end)

    InteractionHandling.run_command(Bot.CommandHandlerMock, interaction, @command_name)

    assert_received :handled
  end

  # Discord refuses an acknowledgement that comes too late (10062 Unknown
  # interaction), and there is then nothing to answer. Neither the server
  # nor the handler may be called, so the mocks expect no call.
  test "logs a refused acknowledgement of a command, ends it not acknowledged and neither resolves the Person nor handles it" do
    interaction = command_interaction(@command_name)

    refusal = %ApiError{
      status_code: 404,
      response: %{code: 10_062, message: "Unknown interaction"}
    }

    expected_line =
      "[error] Could not acknowledge the /ping interaction 1300000000000000004: " <>
        inspect(refusal)

    stub(Bot.CommandHandlerMock, :acknowledgement, fn _interaction ->
      {:answer_later, %{type: 5}}
    end)

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ ->
      {:error, refusal}
    end)

    expect(Bot.ServerMock, :resolve_person, 0, fn _member -> :unexpected end)
    expect(Bot.CommandHandlerMock, :handle, 0, fn _interaction, _resolution -> :ok end)

    log =
      capture_log(fn ->
        assert InteractionHandling.run_command(Bot.CommandHandlerMock, interaction, @command_name) ==
                 {:not_acknowledged, :discord_call_failed}
      end)

    assert log =~ expected_line
  end

  # A bug in a handler, or a Discord call in it that exits, such as a call
  # to Nostrum's rate limiter timing out. The handler may have edited its
  # response before it crashed, so nothing more is answered, but the crash
  # must reach the log and must not take the consumer's task down.
  for {label, crash, expected_crash} <- [
        {"raises", quote(do: raise("handler bug")), "** (RuntimeError)\n"},
        {"exits", quote(do: exit(:timeout)), "** (exit) time out"},
        {"throws", quote(do: throw(:handler_bug)), "** (throw) an atom"}
      ] do
    test "logs a command handler that #{label} as an error and ends the command crashed in its work" do
      interaction = command_interaction(@command_name)

      expected_line =
        "[error] The handler of the /ping interaction 1300000000000000004 crashed: " <>
          unquote(expected_crash)

      stub(Bot.CommandHandlerMock, :acknowledgement, fn _interaction ->
        {:answer_later, %{type: 5}}
      end)

      stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)

      stub(Bot.ServerMock, :resolve_person, fn _member ->
        {:ok, %{person_id: @person_id, created?: false, roles: []}}
      end)

      expect(Bot.CommandHandlerMock, :handle, fn _interaction, _resolution -> unquote(crash) end)

      log =
        capture_log(fn ->
          assert InteractionHandling.run_command(
                   Bot.CommandHandlerMock,
                   interaction,
                   @command_name
                 ) == {:crashed, :work}
        end)

      assert log =~ expected_line
    end
  end

  # The acknowledgement call can exit, as a call to Nostrum's rate limiter
  # timing out during a 429 pause does. Discord may or may not have the
  # acknowledgement, so the command goes no further, as after a refusal.
  test "logs an acknowledgement of a command that exits, ends it not acknowledged and neither resolves the Person nor handles it" do
    interaction = command_interaction(@command_name)

    expected_line =
      "[error] Could not acknowledge the /ping interaction 1300000000000000004: ** (exit) time out"

    stub(Bot.CommandHandlerMock, :acknowledgement, fn _interaction ->
      {:answer_later, %{type: 5}}
    end)

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ ->
      exit(:timeout)
    end)

    expect(Bot.ServerMock, :resolve_person, 0, fn _member -> :unexpected end)
    expect(Bot.CommandHandlerMock, :handle, 0, fn _interaction, _resolution -> :ok end)

    log =
      capture_log(fn ->
        assert InteractionHandling.run_command(Bot.CommandHandlerMock, interaction, @command_name) ==
                 {:not_acknowledged, :discord_call_failed}
      end)

    assert log =~ expected_line
  end

  # A bug in the handler's acknowledgement callback is the handler's, not
  # Discord's, so it is logged as the handler crashing. There is no
  # response to send, so the command goes no further: Discord is not
  # called, nor the server, nor the handler's work.
  test "logs a command handler whose acknowledgement raises as crashed, ends the command crashed in its acknowledgement and goes no further" do
    interaction = command_interaction(@command_name)

    expected_line =
      "[error] The handler of the /ping interaction 1300000000000000004 crashed: " <>
        "** (RuntimeError)\n"

    stub(Bot.CommandHandlerMock, :acknowledgement, fn _interaction -> raise "handler bug" end)
    expect(Bot.DiscordApiMock, :create_interaction_response, 0, fn _interaction, _ -> {:ok} end)
    expect(Bot.ServerMock, :resolve_person, 0, fn _member -> :unexpected end)
    expect(Bot.CommandHandlerMock, :handle, 0, fn _interaction, _resolution -> :ok end)

    log =
      capture_log(fn ->
        assert InteractionHandling.run_command(Bot.CommandHandlerMock, interaction, @command_name) ==
                 {:crashed, :acknowledgement}
      end)

    assert log =~ expected_line
  end

  # The same for a button's handler, whose line names the click's action.
  for {label, crash, expected_crash} <- [
        {"raises", quote(do: raise("handler bug")), "** (RuntimeError)\n"},
        {"exits", quote(do: exit(:timeout)), "** (exit) time out"},
        {"throws", quote(do: throw(:handler_bug)), "** (throw) an atom"}
      ] do
    test "logs a button handler that #{label} as an error and ends the click crashed in its work" do
      interaction = button_interaction("ping")
      {:ok, button_id} = ButtonId.new("ping")

      expected_line =
        "[error] The handler of the button interaction 1300000000000000002 (action ping) " <>
          "crashed: #{unquote(expected_crash)}"

      stub(Bot.ButtonHandlerMock, :acknowledgement, fn _interaction, _button_id ->
        {:answer_later, %{type: 6}}
      end)

      stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)

      stub(Bot.ServerMock, :resolve_person, fn _member ->
        {:ok, %{person_id: @person_id, created?: false, roles: []}}
      end)

      expect(Bot.ButtonHandlerMock, :handle, fn _interaction, _button_id, _resolution ->
        unquote(crash)
      end)

      log =
        capture_log(fn ->
          assert InteractionHandling.run_button(Bot.ButtonHandlerMock, interaction, button_id) ==
                   {:crashed, :work}
        end)

      assert log =~ expected_line
    end
  end

  # The same for a button's handler, as a click on an action its
  # acknowledgement has no answer for would make it raise.
  test "logs a button handler whose acknowledgement raises as crashed, ends the click crashed in its acknowledgement and goes no further" do
    interaction = button_interaction("ping")
    {:ok, button_id} = ButtonId.new("ping")

    expected_line =
      "[error] The handler of the button interaction 1300000000000000002 (action ping) " <>
        "crashed: ** (RuntimeError)\n"

    stub(Bot.ButtonHandlerMock, :acknowledgement, fn _interaction, _button_id ->
      raise "handler bug"
    end)

    expect(Bot.DiscordApiMock, :create_interaction_response, 0, fn _interaction, _ -> {:ok} end)
    expect(Bot.ServerMock, :resolve_person, 0, fn _member -> :unexpected end)

    expect(Bot.ButtonHandlerMock, :handle, 0, fn _interaction, _button_id, _resolution ->
      :ok
    end)

    log =
      capture_log(fn ->
        assert InteractionHandling.run_button(Bot.ButtonHandlerMock, interaction, button_id) ==
                 {:crashed, :acknowledgement}
      end)

    assert log =~ expected_line
  end

  # A handler's top stack frame carries the interaction it was called with,
  # which holds the member's names, when no clause of it matches.
  test "logs a handler that crashes without the arguments its stack frames carry" do
    interaction = button_interaction("ping")
    {:ok, button_id} = ButtonId.new("ping")
    member_name = "SecretMemberName"
    expected_crash = "** (FunctionClauseError)"

    stub(Bot.ButtonHandlerMock, :acknowledgement, fn _interaction, _button_id ->
      {:answer_later, %{type: 6}}
    end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)

    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    expect(Bot.ButtonHandlerMock, :handle, fn _interaction, _button_id, _resolution ->
      unmatched = fn %{display_name: "nobody"} -> :ok end
      unmatched.(%{display_name: member_name})
    end)

    log =
      capture_log(fn ->
        InteractionHandling.run_button(Bot.ButtonHandlerMock, interaction, button_id)
      end)

    assert log =~ expected_crash
    refute log =~ member_name
  end

  # The button router and the consumer check their tables with it while
  # they compile, so a handler that would skip the acknowledgement or the
  # Person, as one built on another behaviour would, fails the build. The
  # /ping command's handler is no button's.
  test "refuses a handler that does not implement the table's behaviour, naming it" do
    handler = PingCommand

    expected_message =
      "Bot.Discord.Infrastructure.PingCommand does not implement " <>
        "Bot.Discord.Infrastructure.ButtonHandler, so it cannot be in its table"

    assert_raise ArgumentError, expected_message, fn ->
      InteractionHandling.ensure_handler!(handler, ButtonHandler)
    end
  end
end
