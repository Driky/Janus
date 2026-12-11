defmodule Bot.Discord.Infrastructure.InteractionLogTest do
  # Not async: a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import ExUnit.CaptureLog
  import Mox

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Infrastructure.Consumer
  alias Bot.Discord.Infrastructure.InteractionLog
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
    assert ended_lines(log) == 1
  end

  # Discord sends every subcommand of a command under the command's one
  # name, so the line names the subcommand too.
  test "logs the info line of a subcommand naming it after its command" do
    interaction = subcommand_interaction("event", "new")

    expected_line =
      ~r/\[info\] Interaction 1300000000000000004 \(command "event new"\) by member 80351110224678912 in Discord server 1100000000000000001 ended in \d+ ms: done\.\n/

    stub(Bot.ServerMock, :new_event_defaults, fn _user_id, _server_id ->
      {:ok, %{time_zone: nil, forum_channel?: true}}
    end)

    log = handle_logging(interaction)

    assert log =~ expected_line
  end

  test "logs one info line naming a click, its button's custom ID, its member, its Discord server and how it ended" do
    interaction = button_interaction("ping")

    expected_line =
      ~r/\[info\] Interaction 1300000000000000002 \(button, custom ID "ping"\) by member 80351110224678912 in Discord server 1100000000000000001 ended in \d+ ms: done\.\n/

    log = handle_logging(interaction)

    assert log =~ expected_line
    assert ended_lines(log) == 1
  end

  # A dropdown is a message component, as a button is, but not one.
  test "logs one info line naming a pick in a dropdown and its dropdown's custom ID" do
    interaction = select_interaction("retired_dropdown", ["0193f1a2-7b3c-7def-8123-456789abcdef"])

    expected_line =
      ~r/\[info\] Interaction 1300000000000000012 \(dropdown, custom ID "retired_dropdown"\) by member 80351110224678912 in Discord server 1100000000000000001 ended in \d+ ms: refused \(unknown_action\)\.\n/

    log = handle_logging(interaction)

    assert log =~ expected_line
    assert ended_lines(log) == 1
  end

  # What the member typed (a title, a description) may name people or
  # places, so it never reaches the log: only IDs and outcome names do.
  test "logs one info line naming a form submission and its form's custom ID, without what the member typed" do
    typed_title = "Picnic at Ada's place"
    typed_description = "Bring something to share."

    interaction =
      modal_submit_interaction("draft_event", %{
        "title" => typed_title,
        "description" => typed_description,
        "start" => "2099-06-12 18:00",
        "duration" => "3h",
        "time_zone" => "Europe/Paris"
      })

    expected_line =
      ~r/\[info\] Interaction 1300000000000000006 \(form submission, custom ID "draft_event"\) by member 80351110224678912 in Discord server 1100000000000000001 ended in \d+ ms: done\.\n/

    stub(Bot.ServerMock, :draft_event, fn _request -> {:ok, drafted_event()} end)

    log = handle_logging(interaction)

    assert log =~ expected_line
    assert ended_lines(log) == 1
    refute log =~ typed_title
    refute log =~ typed_description
  end

  # Discord sends an autocomplete on each keystroke, with what the member
  # typed so far, which may name people or places: the line names the
  # command it is for, never the text.
  test "logs one info line naming an autocomplete and the command it is for, without what the member typed" do
    typed = "Picnic at Ada's place"
    interaction = autocomplete_interaction("event", "view", "name", typed)

    expected_line =
      ~r/\[info\] Interaction 1300000000000000008 \(autocomplete, command "event view"\) by member 80351110224678912 in Discord server 1100000000000000001 ended in \d+ ms: done\.\n/

    log = capture_log(fn -> InteractionLog.run(interaction, fn -> :done end) end)

    assert {log =~ expected_line, log =~ typed} == {true, false}
  end

  # Discord caps a custom ID at 100 characters, but the bot does not take
  # the gateway's word for it: a longer one must not flood the log.
  test "names at most the first 100 characters of an overlong custom ID" do
    interaction = button_interaction(String.duplicate("a", 1_000))
    logged_part = String.duplicate("a", 100)
    expected_fragment = ~s[(button, custom ID "#{logged_part}" <> ...) by member]

    log = handle_logging(interaction)

    assert log =~ expected_fragment
  end

  # Discord caps a command's name at 32 characters; the gateway's word is
  # not taken for it either.
  test "names at most the first 32 characters of an overlong command name" do
    interaction = command_interaction(String.duplicate("a", 1_000))
    logged_part = String.duplicate("a", 32)
    expected_fragment = ~s[(command "#{logged_part}" <> ...) by member]

    log = handle_logging(interaction)

    assert log =~ expected_fragment
  end

  # Discord sends a direct message's interaction with no guild.
  test "says an interaction in a direct message was in no Discord server" do
    interaction = %{command_interaction("ping") | guild_id: nil, member: nil}

    expected_line =
      ~r/\[info\] Interaction 1300000000000000004 \(command "ping"\) by member 80351110224678912 in a direct message ended in \d+ ms: done\.\n/

    log = handle_logging(interaction)

    assert log =~ expected_line
    assert ended_lines(log) == 1
  end

  # So that every line logged while the interaction is handled, by the
  # server client or a handler, can be matched with how it ended.
  test "names the interaction in the metadata of every line logged while it is handled, and no longer after" do
    interaction = command_interaction("ping")
    test_pid = self()

    stub(Bot.ServerMock, :resolve_person, fn _member ->
      send(test_pid, {:metadata_while_handled, Logger.metadata()[:interaction_id]})
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    handle_logging(interaction)

    assert_received {:metadata_while_handled, 1_300_000_000_000_000_004}
    assert Logger.metadata()[:interaction_id] == nil
  end

  # So that alerting can count the refusals and crashes.
  test "emits a telemetry event naming the interaction and how it ended, with how long it took" do
    interaction = button_interaction("rsvp")
    telemetry_event = InteractionLog.telemetry_event()

    expected_metadata = %{
      interaction_id: 1_300_000_000_000_000_002,
      kind: :button,
      custom_id: "rsvp",
      member_id: "80351110224678912",
      server_id: "1100000000000000001",
      outcome: {:refused, :unknown_action}
    }

    attach_telemetry(telemetry_event)

    handle_logging(interaction)

    assert_received {:telemetry, ^telemetry_event, %{duration: duration}, ^expected_metadata}
    assert is_integer(duration) and duration >= 0
  end

  test "emits the telemetry event of a pick in a dropdown as its kind, naming its custom ID" do
    interaction = select_interaction("retired_dropdown", ["0193f1a2-7b3c-7def-8123-456789abcdef"])
    telemetry_event = InteractionLog.telemetry_event()

    expected_metadata = %{
      interaction_id: 1_300_000_000_000_000_012,
      kind: :dropdown,
      custom_id: "retired_dropdown",
      member_id: "80351110224678912",
      server_id: "1100000000000000001",
      outcome: {:refused, :unknown_action}
    }

    attach_telemetry(telemetry_event)

    handle_logging(interaction)

    assert_received {:telemetry, ^telemetry_event, _measurements, ^expected_metadata}
  end

  # An autocomplete's event names the command it is for, never what the
  # member typed.
  test "emits the telemetry event of an autocomplete as its kind, naming the command it is for" do
    interaction = autocomplete_interaction("event", "view", "name", "Picnic at Ada's place")
    telemetry_event = InteractionLog.telemetry_event()

    expected_metadata = %{
      interaction_id: 1_300_000_000_000_000_008,
      kind: :autocomplete,
      command: "event",
      subcommand: "view",
      member_id: "80351110224678912",
      server_id: "1100000000000000001",
      outcome: :done
    }

    attach_telemetry(telemetry_event)

    capture_log(fn -> InteractionLog.run(interaction, fn -> :done end) end)

    assert_received {:telemetry, ^telemetry_event, _measurements, ^expected_metadata}
  end

  # Discord sends every subcommand under its command's one name.
  test "emits the telemetry event of a subcommand naming its command and the subcommand" do
    interaction = subcommand_interaction("event", "new")
    telemetry_event = InteractionLog.telemetry_event()

    expected_metadata = %{
      interaction_id: 1_300_000_000_000_000_004,
      kind: :command,
      command: "event",
      subcommand: "new",
      member_id: "80351110224678912",
      server_id: "1100000000000000001",
      outcome: :done
    }

    stub(Bot.ServerMock, :new_event_defaults, fn _user_id, _server_id ->
      {:ok, %{time_zone: nil, forum_channel?: true}}
    end)

    attach_telemetry(telemetry_event)

    handle_logging(interaction)

    assert_received {:telemetry, ^telemetry_event, _measurements, ^expected_metadata}
  end

  test "names the telemetry event of an interaction that ended" do
    assert InteractionLog.telemetry_event() == [:bot, :interaction, :ended]
  end

  # How each outcome reads, whichever interaction ended so.
  for {outcome, expected_ending} <- [
        {:done, "done"},
        {{:refused, :start_passed}, "refused (start_passed)"},
        {{:answer_failed, :done}, "done, but its answer failed"},
        {{:answer_failed, {:refused, :rejected}}, "refused (rejected), but its answer failed"},
        {{:answer_unknown, :done}, "done, but whether its answer arrived is unknown"},
        {{:answer_unknown, {:refused, :rejected}},
         "refused (rejected), but whether its answer arrived is unknown"},
        {{:not_acknowledged, :discord_call_failed}, "not acknowledged (discord_call_failed)"},
        {{:not_acknowledged, :no_handler}, "not acknowledged (no_handler)"},
        {{:crashed, :acknowledgement}, "crashed (in its acknowledgement)"},
        {{:crashed, :work}, "crashed (in its work)"}
      ] do
    test "ends the line of an interaction that ended #{inspect(outcome)} with #{expected_ending}" do
      interaction = button_interaction("ping")
      outcome = unquote(Macro.escape(outcome))
      expected_ending = ~r/ ended in \d+ ms: #{Regex.escape(unquote(expected_ending))}\.\n/

      {ended, log} =
        with_log([level: :info], fn -> InteractionLog.run(interaction, fn -> outcome end) end)

      assert ended == outcome
      assert log =~ expected_ending
    end
  end

  # A crash outside the handler's callbacks, in the routing or the runner
  # itself, must not take the interaction's line with it.
  test "logs a handling that crashes outside its handler's callbacks as crashed in its handling, without the crash's message" do
    interaction = button_interaction("ping")
    secret = "Ada Lovelace"

    {ended, log} =
      with_log([level: :info], fn ->
        InteractionLog.run(interaction, fn -> raise secret end)
      end)

    assert ended == {:crashed, :handling}
    assert log =~ ~r/\[error\] The handling of the interaction 1300000000000000002 crashed: /
    assert log =~ ~r/ ended in \d+ ms: crashed \(in its handling\)\.\n/
    refute log =~ secret
  end

  # A handler that returns something other than an outcome is a bug, but
  # its interaction still gets its line, naming only the shape it returned.
  test "names only the shape of a result that is not an outcome" do
    interaction = button_interaction("ping")

    {ended, log} =
      with_log([level: :info], fn ->
        InteractionLog.run(interaction, fn -> {:refused, %{title: "Ada's picnic"}} end)
      end)

    assert ended == {:refused, %{title: "Ada's picnic"}}

    assert log =~
             ~r/ ended in \d+ ms: an outcome the bot does not know \(\{:refused, a map\}\)\.\n/

    refute log =~ "Ada"
  end

  defp handle_logging(interaction) do
    capture_log([level: :info], fn ->
      Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
    end)
  end

  defp ended_lines(log), do: length(Regex.scan(~r/\] Interaction \d+ .* ended in \d+ ms: /, log))

  # Other tests may hand the consumer interactions while this one is
  # attached, so a test matches the event of its own interaction.
  defp attach_telemetry(telemetry_event) do
    handler_id = make_ref()
    test_process = self()

    :ok =
      :telemetry.attach(
        handler_id,
        telemetry_event,
        fn name, measurements, metadata, _config ->
          send(test_process, {:telemetry, name, measurements, metadata})
        end,
        nil
      )

    on_exit(fn -> :telemetry.detach(handler_id) end)
  end

  # A draft as the server answers it, for the form submission it drafts.
  defp drafted_event do
    %Event{
      event_id: "0193f1a2-7b3c-7def-8123-456789abcdef",
      title: "Picnic at Ada's place",
      description: "Bring something to share.",
      status: "draft",
      mode: :fixed_date,
      schedule: %EventSchedule{
        starts_at: ~U[2099-06-12 16:00:00Z],
        ends_at: ~U[2099-06-12 19:00:00Z],
        time_zone: "Europe/Paris",
        duration_minutes: 180
      }
    }
  end
end
