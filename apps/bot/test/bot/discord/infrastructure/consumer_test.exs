defmodule Bot.Discord.Infrastructure.ConsumerTest do
  # Not async: the tests set the application environment the consumer reads.
  use ExUnit.Case, async: false
  use ExUnitProperties

  import Bitwise
  import ExUnit.CaptureLog
  import Bot.Test.Interactions
  import Bot.Test.Mailbox
  import Bot.Test.ProcessLog
  import Mox

  alias Bot.Discord.Domain.DiscordMember
  alias Bot.Discord.Infrastructure.Consumer
  alias Bot.Discord.Infrastructure.PingButton
  alias Nostrum.Error.ApiError
  alias Nostrum.Struct.ApplicationCommandInteractionData
  alias Nostrum.Struct.Event.PartialApplication
  alias Nostrum.Struct.Event.Ready
  alias Nostrum.Struct.Guild
  alias Nostrum.Struct.Guild.UnavailableGuild
  alias Nostrum.Struct.Interaction
  alias Nostrum.Struct.User
  alias Nostrum.Struct.WSState

  setup :set_mox_private
  setup :verify_on_exit!

  # Every interaction in a guild reads the acting member's admin rights
  # there; the tests about something else find none.
  setup do
    stub_guild_without_admin_rights()
  end

  setup do
    on_exit(fn -> Application.delete_env(:bot, :test_guild_id) end)
  end

  # Every READY fetches the application's settings to log them; the tests
  # about something else get an application set up as in production.
  setup do
    stub(Bot.DiscordApiMock, :fetch_application, fn -> {:ok, production_application()} end)
    :ok
  end

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"

  # Every interaction resolves the acting member's Person first; the tests
  # about something else find one already registered.
  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    :ok
  end

  @application_id 1_200_000_000_000_000_001

  @ping_command %{
    name: "ping",
    description: "Check that the bot reaches the server",
    type: 1
  }

  # Only members with Administrator see /setup (default_member_permissions
  # "8"), and only in a server (context 0). Its one option is a channel
  # (option type 7) among the server's forums (channel type 15).
  @setup_command %{
    name: "setup",
    description: "Pick the forum channel where the bot posts events",
    type: 1,
    default_member_permissions: "8",
    contexts: [0],
    options: [
      %{
        type: 7,
        name: "forum",
        description:
          "The forum where the bot posts events; it gets locked so only the bot creates posts",
        required: true,
        channel_types: [15]
      }
    ]
  }

  # Every member sees /event, which drafts an event or opens one, but only
  # in a server (context 0), where events belong. Each subcommand is an
  # option of type 1; /event view takes the event's name, a string option
  # (type 3) whose suggestions the bot gives as the member types, at most
  # 100 characters, as a title holds.
  @event_command %{
    name: "event",
    description: "Draft an event, or open your view of one",
    type: 1,
    contexts: [0],
    options: [
      %{
        type: 1,
        name: "new",
        description: "Draft a new event, with a fixed date or as a call for interest"
      },
      %{
        type: 1,
        name: "view",
        description: "Open your private view of an event, found by its name",
        options: [
          %{
            type: 3,
            name: "name",
            description: "The event's name: pick one of the suggestions",
            required: true,
            autocomplete: true,
            max_length: 100
          }
        ]
      }
    ]
  }

  # /events lists the events of the Discord server it runs in, in
  # Discord servers only.
  @events_command %{
    name: "events",
    description: "List the events of this Discord server, with your status in each",
    type: 1,
    contexts: [0]
  }

  @commands [@ping_command, @setup_command, @event_command, @events_command]

  describe "on READY, the /ping, /setup, /event and /events commands" do
    # Guild commands show up at once, so a developer can try a change
    # straight away.
    test "are registered in the test guild when one is configured" do
      test_guild_id = 1_100_000_000_000_000_001
      bot_user = %User{username: "Janus", discriminator: "4821"}
      expected_commands = @commands

      Application.put_env(:bot, :test_guild_id, test_guild_id)
      ready = ready_event(bot_user, [test_guild_id])

      expect(Bot.DiscordApiMock, :bulk_overwrite_guild_commands, fn
        @application_id, ^test_guild_id, ^expected_commands -> {:ok, []}
      end)

      capture_log(fn -> Consumer.handle_event({:READY, ready, %WSState{}}) end)
    end

    # Production has no test guild, and every guild sees global commands.
    test "are registered globally when no test guild is configured" do
      guild_id = 1_100_000_000_000_000_002
      bot_user = %User{username: "Janus", discriminator: "4821"}
      expected_commands = @commands

      ready = ready_event(bot_user, [guild_id])

      expect(Bot.DiscordApiMock, :bulk_overwrite_global_commands, fn
        @application_id, ^expected_commands -> {:ok, []}
      end)

      capture_log(fn -> Consumer.handle_event({:READY, ready, %WSState{}}) end)
    end

    for {label, test_guild_id, expected_line} <- [
          {"in the test guild", 1_100_000_000_000_000_001,
           "[info] Registered the /ping, /setup, /event and /events commands in test guild 1100000000000000001."},
          {"globally", nil,
           "[info] Registered the /ping, /setup, /event and /events commands globally."}
        ] do
      test "logs that they were registered #{label}" do
        test_guild_id = unquote(test_guild_id)
        guild_id = 1_100_000_000_000_000_001
        bot_user = %User{username: "Janus", discriminator: "4821"}
        expected_line = unquote(expected_line)

        Application.put_env(:bot, :test_guild_id, test_guild_id)
        ready = ready_event(bot_user, [guild_id])
        stub_command_registration({:ok, []})

        log = capture_log(fn -> Consumer.handle_event({:READY, ready, %WSState{}}) end)

        assert log =~ expected_line
      end
    end

    # For example when the bot was invited without the applications.commands
    # scope, Discord refuses with 403 Missing Access.
    for {label, test_guild_id, expected_line} <- [
          {"in the test guild", 1_100_000_000_000_000_001,
           "[error] Could not register the /ping, /setup, /event and /events commands in test guild 1100000000000000001: "},
          {"globally", nil,
           "[error] Could not register the /ping, /setup, /event and /events commands globally: "}
        ] do
      test "logs a refused registration #{label} instead of crashing" do
        test_guild_id = unquote(test_guild_id)
        guild_id = 1_100_000_000_000_000_001
        bot_user = %User{username: "Janus", discriminator: "4821"}

        refusal = %ApiError{
          status_code: 403,
          response: %{code: 50_001, message: "Missing Access"}
        }

        expected_line = unquote(expected_line)

        Application.put_env(:bot, :test_guild_id, test_guild_id)
        ready = ready_event(bot_user, [guild_id])
        stub_command_registration({:error, refusal})

        log = capture_log(fn -> Consumer.handle_event({:READY, ready, %WSState{}}) end)

        assert log =~ expected_line
      end
    end
  end

  describe "on READY" do
    setup do
      stub_command_registration({:ok, []})
    end

    test "logs that the bot is ready, with its guilds, and that the test guild is among them" do
      test_guild_id = 1_100_000_000_000_000_001
      other_guild_id = 1_100_000_000_000_000_002
      bot_user = %User{username: "Janus", discriminator: "4821"}

      expected_log =
        "[info] Discord bot ready as Janus#4821. " <>
          "Guilds: 1100000000000000001, 1100000000000000002. " <>
          "Test guild 1100000000000000001 is among them."

      Application.put_env(:bot, :test_guild_id, test_guild_id)
      ready = ready_event(bot_user, [test_guild_id, other_guild_id])

      log = capture_log(fn -> Consumer.handle_event({:READY, ready, %WSState{}}) end)

      assert log =~ expected_log
    end

    test "warns when the test guild is not among the bot's guilds" do
      test_guild_id = 1_100_000_000_000_000_001
      other_guild_id = 1_100_000_000_000_000_002
      bot_user = %User{username: "Janus", discriminator: "4821"}

      expected_log =
        "[warning] Discord bot ready as Janus#4821. " <>
          "Guilds: 1100000000000000002. " <>
          "Test guild 1100000000000000001 is not among them: invite the bot to it."

      Application.put_env(:bot, :test_guild_id, test_guild_id)
      ready = ready_event(bot_user, [other_guild_id])

      log = capture_log(fn -> Consumer.handle_event({:READY, ready, %WSState{}}) end)

      assert log =~ expected_log
    end

    test "logs only readiness and guilds when no test guild is configured" do
      guild_id = 1_100_000_000_000_000_002
      bot_user = %User{username: "Janus", discriminator: "4821"}
      expected_log = "[info] Discord bot ready as Janus#4821. Guilds: 1100000000000000002.\n"

      ready = ready_event(bot_user, [guild_id])

      log = capture_log(fn -> Consumer.handle_event({:READY, ready, %WSState{}}) end)

      assert log =~ expected_log
    end

    # A bot that has just been created is in no guild until someone invites it.
    test "says the bot is in no guild when its guild list is empty" do
      bot_user = %User{username: "Janus", discriminator: "4821"}
      expected_log = "[info] Discord bot ready as Janus#4821. Guilds: none.\n"

      ready = ready_event(bot_user, [])

      log = capture_log(fn -> Consumer.handle_event({:READY, ready, %WSState{}}) end)

      assert log =~ expected_log
    end

    property "finds the test guild wherever it sits in the bot's guild list" do
      bot_user = %User{username: "Janus", discriminator: "4821"}

      check all other_guild_ids <- list_of(snowflake()),
                test_guild_id <- snowflake(),
                position <- integer(0..length(other_guild_ids)) do
        expected_log = "Test guild #{test_guild_id} is among them."

        Application.put_env(:bot, :test_guild_id, test_guild_id)
        guild_ids = List.insert_at(other_guild_ids, position, test_guild_id)
        ready = ready_event(bot_user, guild_ids)

        log = capture_log(fn -> Consumer.handle_event({:READY, ready, %WSState{}}) end)

        assert log =~ expected_log
      end
    end
  end

  describe "on READY, the application's settings" do
    setup do
      stub_command_registration({:ok, []})
    end

    # Proves the Discord Developer Portal settings from the log alone,
    # without anyone handling the token.
    test "are logged in one line with only the facts that show the portal settings" do
      expected_line =
        "[info] Discord application 1200000000000000001 (Janus): public bot off, " <>
          "requires code grant off, privileged intents none (flags 0), " <>
          "owned by team 1400000000000000001 (Janus team), install link none.\n"

      log = ready_log_with_application({:ok, production_application()})

      assert log =~ expected_line
    end

    for {setting, overrides, expected_fragment} <- [
          {"Public Bot", %{"bot_public" => true}, "public bot on, requires code grant off,"},
          {"Requires OAuth2 Code Grant", %{"bot_require_code_grant" => true},
           "public bot off, requires code grant on,"}
        ] do
      test "say so when #{setting} is on" do
        overrides = unquote(Macro.escape(overrides))
        expected_fragment = unquote(expected_fragment)
        application = Map.merge(production_application(), overrides)

        log = ready_log_with_application({:ok, application})

        assert log =~ expected_fragment
      end
    end

    # The application flags Discord sets for the Privileged Gateway Intents
    # switches: the full intent once the bot is verified, the limited one
    # before. Other flags, such as APPLICATION_COMMAND_BADGE (1 << 23), are
    # no intent.
    for {label, flags, expected_fragment} <- [
          {"presence", 1 <<< 12, "privileged intents GATEWAY_PRESENCE (flags 4096)"},
          {"limited presence", 1 <<< 13,
           "privileged intents GATEWAY_PRESENCE_LIMITED (flags 8192)"},
          {"server members", 1 <<< 14, "privileged intents GATEWAY_GUILD_MEMBERS (flags 16384)"},
          {"limited server members", 1 <<< 15,
           "privileged intents GATEWAY_GUILD_MEMBERS_LIMITED (flags 32768)"},
          {"message content", 1 <<< 18,
           "privileged intents GATEWAY_MESSAGE_CONTENT (flags 262144)"},
          {"limited message content", 1 <<< 19,
           "privileged intents GATEWAY_MESSAGE_CONTENT_LIMITED (flags 524288)"},
          {"several intents among other flags", (1 <<< 23) + (1 <<< 15) + (1 <<< 19),
           "privileged intents GATEWAY_GUILD_MEMBERS_LIMITED, " <>
             "GATEWAY_MESSAGE_CONTENT_LIMITED (flags 8945664)"},
          {"no intent among other flags", 1 <<< 23, "privileged intents none (flags 8388608)"}
        ] do
      test "name the privileged intents that are on: #{label}" do
        flags = unquote(flags)
        expected_fragment = unquote(expected_fragment)
        application = %{production_application() | "flags" => flags}

        log = ready_log_with_application({:ok, application})

        assert log =~ expected_fragment
      end
    end

    # Discord answers team: null for an application that a user owns. The
    # user's account is left out: it is enough to see that no team owns it.
    test "say when the application is owned by a user instead of a team" do
      application = %{production_application() | "team" => nil}
      expected_fragment = "owned by a user, not a team,"

      log = ready_log_with_application({:ok, application})

      assert log =~ expected_fragment
    end

    # The Install Link setting of the Installation page: Discord Provided
    # Link sets install_params, Custom URL sets custom_install_url, and None
    # sets neither. A private bot needs None.
    for {setting, overrides, expected_fragment} <- [
          {"Discord Provided Link",
           %{
             "install_params" => %{
               "scopes" => ["bot", "applications.commands"],
               "permissions" => "0"
             }
           }, "install link Discord provided (install_params)."},
          {"Custom URL", %{"custom_install_url" => "https://example.com/install"},
           "install link custom URL."}
        ] do
      test "say which install link is set: #{setting}" do
        overrides = unquote(Macro.escape(overrides))
        expected_fragment = unquote(expected_fragment)
        application = Map.merge(production_application(), overrides)

        log = ready_log_with_application({:ok, application})

        assert log =~ expected_fragment
      end
    end

    # Discord Provided Link also keeps default install settings per
    # installation context, under integration_types_config: "0" for a guild
    # install and "1" for a user install. The line names every place that
    # holds them, so "install link none" means none of them does.
    for {label, overrides, expected_fragment} <- [
          {"guild install",
           %{
             "integration_types_config" => %{
               "0" => %{"oauth2_install_params" => %{"scopes" => ["bot"], "permissions" => "0"}}
             }
           }, "install link Discord provided (guild install)."},
          {"user install",
           %{
             "integration_types_config" => %{
               "1" => %{"oauth2_install_params" => %{"scopes" => ["applications.commands"]}}
             }
           }, "install link Discord provided (user install)."},
          {"every place",
           %{
             "install_params" => %{"scopes" => ["bot"], "permissions" => "0"},
             "integration_types_config" => %{
               "0" => %{"oauth2_install_params" => %{"scopes" => ["bot"], "permissions" => "0"}},
               "1" => %{"oauth2_install_params" => %{"scopes" => ["applications.commands"]}}
             }
           }, "install link Discord provided (install_params, guild install, user install)."}
        ] do
      test "say where the Discord provided link's install settings are: #{label}" do
        overrides = unquote(Macro.escape(overrides))
        expected_fragment = unquote(expected_fragment)
        application = Map.merge(production_application(), overrides)

        log = ready_log_with_application({:ok, application})

        assert log =~ expected_fragment
      end
    end

    # Discord leaves out the key of a setting that is not chosen, but may
    # also answer it as null.
    # An installation context that is on without install settings, as on an
    # application with Install Link None, holds no oauth2_install_params.
    # Discord's API may change, so a value that is not an object where one
    # is expected counts as no setting too.
    for {label, integration_types_config} <- [
          {"null integration_types_config", nil},
          {"list integration_types_config", []},
          {"null installation context", %{"0" => nil}},
          {"installation context without install settings", %{"0" => %{}, "1" => %{}}},
          {"null install settings", %{"0" => %{"oauth2_install_params" => nil}}}
        ] do
      test "read a #{label} as no install link" do
        integration_types_config = unquote(Macro.escape(integration_types_config))
        expected_fragment = "install link none."

        application =
          Map.put(production_application(), "integration_types_config", integration_types_config)

        log = ready_log_with_application({:ok, application})

        assert log =~ expected_fragment
      end
    end

    for key <- ["install_params", "custom_install_url"] do
      test "read a null #{key} as no install link" do
        application = Map.put(production_application(), unquote(key), nil)
        expected_fragment = "install link none."

        log = ready_log_with_application({:ok, application})

        assert log =~ expected_fragment
      end
    end

    # For example when Discord's API is down. The /ping registration, which
    # comes first, still happens: its expectation is verified on exit.
    test "are replaced by a warning when Discord refuses to give them" do
      refusal = %ApiError{status_code: 503, response: "upstream connect error"}
      expected_line = "[warning] Could not fetch the Discord application's settings: "

      expect(Bot.DiscordApiMock, :bulk_overwrite_global_commands, fn _app, _commands ->
        {:ok, []}
      end)

      log = ready_log_with_application({:error, refusal})

      assert log =~ expected_line
    end

    # Discord documents flags as optional, and its API may change. The
    # answer itself is never logged, since it holds more than these facts.
    test "are replaced by a warning when Discord's answer lacks one of them" do
      application = Map.delete(production_application(), "flags")

      expected_line =
        "[warning] Could not read the Discord application's settings: the answer lacks " <>
          "one of id, name, bot_public, bot_require_code_grant, flags and team.\n"

      log = ready_log_with_application({:ok, application})

      assert log =~ expected_line
    end
  end

  describe "on a /ping interaction" do
    # The server may take up to the ping's 3 seconds, and Discord drops an
    # interaction that gets no response within 3 seconds, so the bot first
    # says it is working on it, visible only to the member who asked.
    test "first acknowledges it with a private deferred response" do
      interaction = ping_interaction()
      expected_response = %{type: 5, data: %{flags: 64}}

      expect(Bot.DiscordApiMock, :create_interaction_response, fn
        ^interaction, ^expected_response -> {:ok}
      end)

      stub(Bot.ServerMock, :ping, fn -> {:ok, "pong"} end)
      stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _ -> {:ok, %{}} end)

      Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
    end

    # Discord's 3 seconds run until the deferral, so the Person is resolved
    # after it, and before the command itself runs.
    test "then resolves the acting member's Person, before pinging" do
      interaction = ping_interaction()

      expected_member = %DiscordMember{
        user_id: "80351110224678912",
        display_name: "Ada",
        server_id: "1100000000000000001"
      }

      expected_calls = [:deferred, {:resolved, expected_member}, :pinged]
      test_pid = self()

      stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ ->
        send(test_pid, :deferred)
        {:ok}
      end)

      expect(Bot.ServerMock, :resolve_person, fn member ->
        send(test_pid, {:resolved, member})
        {:ok, %{person_id: @person_id, created?: false, roles: []}}
      end)

      expect(Bot.ServerMock, :ping, fn ->
        send(test_pid, :pinged)
        {:ok, "pong"}
      end)

      stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _ -> {:ok, %{}} end)

      Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})

      assert received_in_order(length(expected_calls)) == expected_calls
    end

    # The Person ID only: the display name is personal data.
    test "logs the Person registered on the member's first interaction, by ID only" do
      interaction = ping_interaction()
      new_person_id = "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10"

      expected_line =
        "[info] Registered Person #{new_person_id} for the member acting in interaction 1300000000000000001."

      stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)

      expect(Bot.ServerMock, :resolve_person, fn _member ->
        {:ok, %{person_id: new_person_id, created?: true, roles: []}}
      end)

      stub(Bot.ServerMock, :ping, fn -> {:ok, "pong"} end)
      stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _ -> {:ok, %{}} end)

      log =
        capture_log(fn ->
          Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
        end)

      assert {log =~ expected_line, log =~ "Ada"} == {true, false}
    end

    # Every interaction resolves the Person: an info line for each would
    # bury the log, which has one line per interaction already, how it
    # ended. A guard: the creation line's test drives the code.
    test "logs nothing at info but how the interaction ended for a member whose Person already exists" do
      interaction = ping_interaction()

      stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)
      stub(Bot.ServerMock, :ping, fn -> {:ok, "pong"} end)
      stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _ -> {:ok, %{}} end)

      log =
        capture_log([level: :info], fn ->
          Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
        end)

      assert [ended_line] = String.split(log, "\n", trim: true)
      assert ended_line =~ "[info] Interaction 1300000000000000001 ("
    end

    # The member asked for a ping, which works without their Person. The
    # server client has already logged why the server call failed.
    test "answers the ping as usual and logs it went on when the Person cannot be resolved" do
      interaction = ping_interaction()

      expected_edit = %{
        content: ~s(Up: the server answered "pong" to a ping.),
        components: PingButton.components()
      }

      expected_line =
        "[warning] Went on with interaction 1300000000000000001 without the acting Person: " <>
          "resolving it failed (:timeout)."

      stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)
      expect(Bot.ServerMock, :resolve_person, fn _member -> {:error, :timeout} end)
      expect(Bot.ServerMock, :ping, fn -> {:ok, "pong"} end)

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn
        ^interaction, ^expected_edit -> {:ok, %{}}
      end)

      log =
        capture_log(fn ->
          Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
        end)

      assert log =~ expected_line
    end

    # A bug in the translation, the use case or the server port must not
    # cost the member the answer to their ping.
    for {label, failing_resolution, expected_crash} <- [
          {"raises", quote(do: fn _member -> raise ArgumentError, "bad member" end),
           "** (ArgumentError)\n"},
          {"exits", quote(do: fn _member -> exit(:bad_member) end), "** (exit) :bad_member"},
          {"throws", quote(do: fn _member -> throw(:bad_member) end), "** (throw) an atom"}
        ] do
      test "answers the ping as usual and logs the crash when resolving the Person #{label}" do
        interaction = ping_interaction()

        expected_edit = %{
          content: ~s(Up: the server answered "pong" to a ping.),
          components: PingButton.components()
        }

        expected_line =
          "[error] Resolving the acting Person of interaction 1300000000000000001 crashed: " <>
            unquote(expected_crash)

        stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)
        expect(Bot.ServerMock, :resolve_person, unquote(failing_resolution))
        expect(Bot.ServerMock, :ping, fn -> {:ok, "pong"} end)

        expect(Bot.DiscordApiMock, :edit_interaction_response, fn
          ^interaction, ^expected_edit -> {:ok, %{}}
        end)

        log =
          capture_log(fn ->
            Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
          end)

        assert log =~ expected_line
      end
    end

    # Nostrum always hands over the user as a %User{}, so this takes a shape
    # the translation does not expect, as a change in Nostrum's structs
    # would: a FunctionClauseError, whose stack frame carries the whole
    # interaction as its argument.
    test "logs a crash while resolving the Person without the member's names" do
      nickname = "SecretNick"
      global_name = "SecretGlobal"

      expected_crash = "** (FunctionClauseError)\n"

      interaction = %Interaction{
        ping_interaction()
        | member: %Guild.Member{user_id: 80_351_110_224_678_912, nick: nickname},
          user: %{id: 80_351_110_224_678_912, username: "ada", global_name: global_name}
      }

      stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)
      stub(Bot.ServerMock, :ping, fn -> {:ok, "pong"} end)
      stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _ -> {:ok, %{}} end)

      log =
        capture_log(fn ->
          Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
        end)

      assert log =~ expected_crash
      refute log =~ nickname
      refute log =~ global_name
    end

    test "then pings the server, edits the response into the server's answer and ends the command done" do
      interaction = ping_interaction()

      expected_edit = %{
        content: ~s(Up: the server answered "pong" to a ping.),
        components: PingButton.components()
      }

      expected_calls = [:deferred, :pinged, {:edited, expected_edit}]
      test_pid = self()

      stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ ->
        send(test_pid, :deferred)
        {:ok}
      end)

      expect(Bot.ServerMock, :ping, fn ->
        send(test_pid, :pinged)
        {:ok, "pong"}
      end)

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn ^interaction, edit ->
        send(test_pid, {:edited, edit})
        {:ok, %{}}
      end)

      ended = Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})

      assert received_in_order(length(expected_calls)) == expected_calls
      assert ended == :done
    end

    # Discord answers the acknowledgement with 204 and no body, but Nostrum
    # returns {:ok, body} for a 200, which Discord sends when asked for the
    # created response, so the bot goes on the same way.
    test "goes on to ping and edit the response when the acknowledgement comes back with a body" do
      interaction = ping_interaction()
      acknowledgement_body = %{"type" => 5}

      expected_edit = %{
        content: ~s(Up: the server answered "pong" to a ping.),
        components: PingButton.components()
      }

      stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ ->
        {:ok, acknowledgement_body}
      end)

      expect(Bot.ServerMock, :ping, fn -> {:ok, "pong"} end)

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn
        ^interaction, ^expected_edit -> {:ok, %{}}
      end)

      Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
    end

    # Telling whether the server is up is the ping's work, so a ping that
    # fails is answered with the work done.
    test "edits the response into the failure reply, and ends the command done, when the ping fails" do
      interaction = ping_interaction()

      expected_edit = %{
        content: "Down: the ping to the server failed.",
        components: PingButton.components()
      }

      stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)
      expect(Bot.ServerMock, :ping, fn -> {:error, :timeout} end)

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn
        ^interaction, ^expected_edit -> {:ok, %{}}
      end)

      assert Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}}) == :done
    end

    # Once the response is deferred, Discord shows the bot thinking until it
    # is edited, so a bug in the use case or the server port must not leave
    # it there.
    for {label, failing_ping} <- [
          {"raises", quote(do: fn -> raise ArgumentError, "bad ping" end)},
          {"exits", quote(do: fn -> exit(:bad_ping) end)},
          {"throws", quote(do: fn -> throw(:bad_ping) end)}
        ] do
      @tag :capture_log
      test "edits the response into the failure reply when the ping #{label}, and ends the command refused as crashed" do
        interaction = ping_interaction()

        expected_edit = %{
          content: "Down: the ping to the server failed.",
          components: PingButton.components()
        }

        stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)
        expect(Bot.ServerMock, :ping, unquote(failing_ping))

        expect(Bot.DiscordApiMock, :edit_interaction_response, fn
          ^interaction, ^expected_edit -> {:ok, %{}}
        end)

        assert Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}}) ==
                 {:refused, :crashed}
      end
    end

    test "logs a ping that crashes as an error" do
      interaction = ping_interaction()
      crash_message = "bad ping"

      expected_line =
        "[error] The ping for the /ping interaction 1300000000000000001 crashed: " <>
          "** (ArgumentError)\n"

      stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)
      expect(Bot.ServerMock, :ping, fn -> raise ArgumentError, crash_message end)
      stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _ -> {:ok, %{}} end)

      log =
        capture_log(fn ->
          Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
        end)

      assert log =~ expected_line
    end

    # An exit reason can hold whatever the crashed process held, such as a
    # member's names, so the log says only what kind of term it was.
    test "logs a ping that exits without the terms its exit reason holds" do
      interaction = ping_interaction()
      member_name = "SecretMemberName"
      expected_crash = "** (exit) a tuple of 2 elements"

      stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)
      expect(Bot.ServerMock, :ping, fn -> exit({:bad_member, %{display_name: member_name}}) end)
      stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _ -> {:ok, %{}} end)

      log =
        capture_log(fn ->
          Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
        end)

      assert log =~ expected_crash
      refute log =~ member_name
    end

    # Discord refuses a response that comes too late (10062 Unknown
    # interaction), and there is then no response to edit. No expectation is
    # set on the server or on editing, so either call fails the test.
    test "logs a refused acknowledgement and goes no further" do
      interaction = ping_interaction()

      refusal = %ApiError{
        status_code: 404,
        response: %{code: 10_062, message: "Unknown interaction"}
      }

      expected_line = "[error] Could not acknowledge the /ping interaction 1300000000000000001: "

      expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ ->
        {:error, refusal}
      end)

      log =
        capture_log(fn ->
          Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
        end)

      assert log =~ expected_line
    end

    # For example once the interaction's token has expired, 15 minutes after
    # the command.
    test "logs a refused edit of the response and ends the command done with its answer failed" do
      interaction = ping_interaction()

      refusal = %ApiError{
        status_code: 401,
        response: %{code: 50_027, message: "Invalid Webhook Token"}
      }

      expected_line =
        "[error] Could not edit the response to the /ping interaction 1300000000000000001: "

      stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)
      stub(Bot.ServerMock, :ping, fn -> {:ok, "pong"} end)

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _ ->
        {:error, refusal}
      end)

      {ended, log} =
        with_log(fn ->
          Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
        end)

      assert log =~ expected_line
      assert ended == {:answer_failed, :done}
    end

    # An exit, as Nostrum's rate limiter timing out gives, is not Discord
    # refusing: the edit may have reached it, and the ping was done.
    test "logs an edit of the response that crashes and ends done, with whether its answer arrived unknown" do
      interaction = ping_interaction()

      expected_line =
        "[error] The call to Discord that edits the response to the /ping interaction " <>
          "1300000000000000001 crashed, so whether Discord got it is unknown: ** (exit) time out"

      stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)
      stub(Bot.ServerMock, :ping, fn -> {:ok, "pong"} end)

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _ ->
        exit(:timeout)
      end)

      {ended, log} =
        with_log(fn ->
          Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
        end)

      assert log =~ expected_line
      refute log =~ "The handler of"
      assert ended == {:answer_unknown, :done}
    end
  end

  # The bot registers no other command, but Discord can still deliver, for
  # example, a command left registered by an older version. No mock expects
  # a call, so any call to Discord or the server fails the test.
  describe "a command with no handler" do
    @tag :capture_log
    test "is ignored, and ends not acknowledged for want of a handler" do
      interaction = %{
        ping_interaction()
        | data: %ApplicationCommandInteractionData{name: "retired", type: 1}
      }

      assert Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}}) ==
               {:not_acknowledged, :no_handler}
    end

    # Its member sees "This interaction failed", so the log says why.
    test "is logged as a warning naming the interaction and the command" do
      interaction = %{
        ping_interaction()
        | data: %ApplicationCommandInteractionData{name: "retired", type: 1}
      }

      expected_line =
        "[warning] The command interaction 1300000000000000001 is ignored: " <>
          ~s(the bot has no handler for the command "retired".)

      log =
        capture_log(fn ->
          Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
        end)

      assert log =~ expected_line
    end
  end

  # A newer version that marks another option for autocomplete registers
  # it when it connects, and during a rolling deploy both bots get every
  # autocomplete: the older one, which suggests nothing for that option,
  # leaves it to the newer one, as it does a command it has no handler
  # for. No mock expects a call, so any call to Discord or the server fails
  # the test.
  describe "an autocomplete of an option the bot suggests nothing for" do
    for {label, name, path, option, logged} <- [
          {"a command whose handler suggests nothing", "setup", [], "forum", ~s("setup")},
          {"an option its command does not mark for autocomplete", "event", ["new"], "title",
           ~s("event new")}
        ] do
      test "is ignored, logged as a warning, and ends not acknowledged for want of a handler, for #{label}" do
        interaction = autocomplete_at(unquote(name), unquote(path), unquote(option), "pic")

        expected_line =
          "[warning] The autocomplete interaction #{interaction.id} is ignored: the bot " <>
            "suggests nothing for the option \"#{unquote(option)}\" of the command " <>
            unquote(logged) <> "."

        {ended, log} =
          with_log(fn ->
            Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
          end)

        assert {ended, log =~ expected_line} == {{:not_acknowledged, :no_handler}, true}
      end
    end
  end

  # A newer version that adds a subcommand registers it when it connects.
  # During a rolling deploy both bots get every interaction, so the older
  # one, which does not know the subcommand, gets it too: it leaves it to
  # the newer one, as it does a command it has no handler for, rather than
  # answer first with something else. No mock expects a call, so any call
  # to Discord or the server fails the test.
  describe "a subcommand with no handler" do
    @tag :capture_log
    test "is ignored, and ends not acknowledged for want of a handler" do
      interaction = subcommand_interaction("event", "rename")

      assert Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}}) ==
               {:not_acknowledged, :no_handler}
    end

    # Its member sees "This interaction failed" when no bot answers, so the
    # log names what went unanswered.
    test "is logged as a warning naming the interaction, the command and the subcommand" do
      interaction = subcommand_interaction("event", "rename")

      expected_line =
        "[warning] The command interaction #{interaction.id} is ignored: " <>
          ~s(the bot has no handler for the command "event rename".)

      log =
        capture_log(fn ->
          Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
        end)

      assert log =~ expected_line
    end
  end

  # The click reaches its handler through the button router, which catches
  # whatever the handler raises, a mock's unexpected call or unmatched
  # arguments included. So the mocks send what they get to the test, which
  # asserts on it there, and every click runs through
  # capture_interaction_log/1, which fails on a crashed handler.
  describe "on a Ping again click" do
    # The click updates the private reply the button sits on, rather than
    # posting a new one, and the server may take up to the ping's 3 seconds.
    test "first acknowledges it with a deferred update of the reply it sits on" do
      interaction = button_interaction("ping")
      expected_response = %{type: 6}
      test_pid = self()

      expect(Bot.DiscordApiMock, :create_interaction_response, fn received, response ->
        send(test_pid, {:acknowledged, received, response})
        {:ok}
      end)

      stub(Bot.ServerMock, :ping, fn -> {:ok, "pong"} end)
      stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _ -> {:ok, %{}} end)

      capture_interaction_log(fn ->
        Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
      end)

      assert_received {:acknowledged, ^interaction, ^expected_response}
    end

    # A click is an interaction too, and may be the member's first: Discord's
    # 3 seconds run until the acknowledgement, so the Person is resolved
    # after it, and before the ping.
    test "then resolves the clicking member's Person, before pinging" do
      interaction = button_interaction("ping")

      expected_member = %DiscordMember{
        user_id: "80351110224678912",
        display_name: "Ada",
        server_id: "1100000000000000001"
      }

      expected_calls = [:deferred, {:resolved, expected_member}, :pinged]
      test_pid = self()

      stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ ->
        send(test_pid, :deferred)
        {:ok}
      end)

      expect(Bot.ServerMock, :resolve_person, fn member ->
        send(test_pid, {:resolved, member})
        {:ok, %{person_id: @person_id, created?: false, roles: []}}
      end)

      expect(Bot.ServerMock, :ping, fn ->
        send(test_pid, :pinged)
        {:ok, "pong"}
      end)

      stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _ -> {:ok, %{}} end)

      capture_interaction_log(fn ->
        Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
      end)

      assert received_in_order(length(expected_calls)) == expected_calls
    end

    # The ping works without the member's Person, so the click is answered
    # the same; the warning says which interaction went on without it.
    test "answers the click as usual and logs it went on when the Person cannot be resolved" do
      interaction = button_interaction("ping")

      expected_edit = %{
        content: ~s(Up: the server answered "pong" to a ping.),
        components: PingButton.components()
      }

      expected_line =
        "[warning] Went on with interaction 1300000000000000002 without the acting Person: " <>
          "resolving it failed (:timeout)."

      test_pid = self()

      stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)
      expect(Bot.ServerMock, :resolve_person, fn _member -> {:error, :timeout} end)
      stub(Bot.ServerMock, :ping, fn -> {:ok, "pong"} end)

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn received, edit ->
        send(test_pid, {:edited, received, edit})
        {:ok, %{}}
      end)

      log =
        capture_interaction_log(fn ->
          Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
        end)

      assert_received {:edited, ^interaction, ^expected_edit}
      assert log =~ expected_line
    end

    # The edit carries the button again, so it can be clicked again.
    test "then pings the server and edits the reply into the server's answer and the button" do
      interaction = button_interaction("ping")

      expected_edit = %{
        content: ~s(Up: the server answered "pong" to a ping.),
        components: PingButton.components()
      }

      expected_calls = [:deferred, :pinged, {:edited, interaction, expected_edit}]
      test_pid = self()

      stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ ->
        send(test_pid, :deferred)
        {:ok}
      end)

      expect(Bot.ServerMock, :ping, fn ->
        send(test_pid, :pinged)
        {:ok, "pong"}
      end)

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn received, edit ->
        send(test_pid, {:edited, received, edit})
        {:ok, %{}}
      end)

      capture_interaction_log(fn ->
        Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
      end)

      assert received_in_order(length(expected_calls)) == expected_calls
    end

    # A deferred update shows nothing new: the reply keeps the previous
    # answer until it is edited, so a bug in the use case or the server port
    # must still end in an edit with this ping's answer.
    test "edits the reply into the failure reply when the ping crashes" do
      interaction = button_interaction("ping")
      crash_message = "bad ping"

      expected_edit = %{
        content: "Down: the ping to the server failed.",
        components: PingButton.components()
      }

      expected_line =
        "[error] The ping for the Ping again interaction 1300000000000000002 crashed: " <>
          "** (ArgumentError)\n"

      test_pid = self()

      stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)
      expect(Bot.ServerMock, :ping, fn -> raise ArgumentError, crash_message end)

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn received, edit ->
        send(test_pid, {:edited, received, edit})
        {:ok, %{}}
      end)

      log =
        capture_interaction_log(fn ->
          Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
        end)

      assert_received {:edited, ^interaction, ^expected_edit}
      assert log =~ expected_line
    end

    # No expectation is set on the server or on editing, so either call
    # raises inside the handler. The interaction handling catches that and
    # logs the handler as crashed, and capture_interaction_log/1 fails the
    # test on it.
    test "logs a refused acknowledgement and goes no further" do
      interaction = button_interaction("ping")

      refusal = %ApiError{
        status_code: 404,
        response: %{code: 10_062, message: "Unknown interaction"}
      }

      expected_line =
        "[error] Could not acknowledge the button interaction 1300000000000000002 " <>
          "(action ping): "

      expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ ->
        {:error, refusal}
      end)

      log =
        capture_interaction_log(fn ->
          Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
        end)

      assert log =~ expected_line
    end

    # For example once the click's interaction token has expired, 15
    # minutes after the click.
    test "logs a refused edit of the reply" do
      interaction = button_interaction("ping")

      refusal = %ApiError{
        status_code: 401,
        response: %{code: 50_027, message: "Invalid Webhook Token"}
      }

      expected_line =
        "[error] Could not edit the response to the Ping again interaction " <>
          "1300000000000000002: "

      stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)
      stub(Bot.ServerMock, :ping, fn -> {:ok, "pong"} end)

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _ ->
        {:error, refusal}
      end)

      log =
        capture_interaction_log(fn ->
          Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
        end)

      assert log =~ expected_line
    end
  end

  describe "on a button click" do
    # The click goes through the button router, which answers a button it
    # has no route for, such as one an older version posted.
    @tag :capture_log
    test "answers privately that a button with no route no longer works" do
      interaction = button_interaction("rsvp")

      expected_response = %{
        type: 4,
        data: %{content: "This button no longer works.", flags: 64}
      }

      test_pid = self()

      expect(Bot.DiscordApiMock, :create_interaction_response, fn received, response ->
        send(test_pid, {:answered, received, response})
        {:ok}
      end)

      Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})

      assert_received {:answered, ^interaction, ^expected_response}
    end
  end

  # A pick in a dropdown goes through the select router, which answers a
  # dropdown it has no route for, such as one an older version posted.
  describe "a pick in a dropdown" do
    @tag :capture_log
    test "answers privately that a dropdown with no route no longer works" do
      custom_id = "event_dates"
      string_select = 3
      chosen_values = ["2026-12-12"]
      test_pid = self()

      interaction = %{
        button_interaction(custom_id)
        | data: %ApplicationCommandInteractionData{
            custom_id: custom_id,
            component_type: string_select,
            values: chosen_values
          }
      }

      expected_response = %{
        type: 4,
        data: %{content: "This dropdown no longer works.", flags: 64}
      }

      expect(Bot.DiscordApiMock, :create_interaction_response, fn received, response ->
        send(test_pid, {:answered, received, response})
        {:ok}
      end)

      Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})

      assert_received {:answered, ^interaction, ^expected_response}
    end
  end

  # The bot posts buttons and string selects only, so another component,
  # such as a user select, is no interaction it handles. No mock expects a
  # call, and a call the consumer makes for an interaction is guarded and
  # logged, not raised, so the test process must log nothing at all.
  describe "a message component other than a button or a string select" do
    test "is ignored: a choice in a user select menu" do
      custom_id = "event_organizers"
      user_select = 5
      chosen_values = ["80351110224678912"]

      interaction = %{
        button_interaction(custom_id)
        | data: %ApplicationCommandInteractionData{
            custom_id: custom_id,
            component_type: user_select,
            values: chosen_values
          }
      }

      {_handled, log} =
        with_log_of([self()], fn ->
          Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
        end)

      assert log == ""
    end
  end

  # Nostrum sends GUILD_AVAILABLE for the guilds READY listed and GUILD_CREATE
  # for a guild the bot joins while running.
  for event_name <- [:GUILD_AVAILABLE, :GUILD_CREATE] do
    describe "on #{event_name}" do
      @event_name event_name

      test "logs that the bot is connected to the test guild" do
        test_guild_id = 1_100_000_000_000_000_001
        test_guild_name = "Janus test"
        expected_log = "[info] Connected to test guild Janus test (1100000000000000001).\n"

        Application.put_env(:bot, :test_guild_id, test_guild_id)
        guild = %Guild{id: test_guild_id, name: test_guild_name}

        log = capture_log(fn -> Consumer.handle_event({@event_name, guild, %WSState{}}) end)

        assert log =~ expected_log
      end

      test "logs the connection to a guild other than the test guild as a plain guild" do
        test_guild_id = 1_100_000_000_000_000_001
        other_guild_id = 1_100_000_000_000_000_002
        other_guild_name = "Friends"
        expected_log = "[info] Connected to guild Friends (1100000000000000002).\n"

        Application.put_env(:bot, :test_guild_id, test_guild_id)
        guild = %Guild{id: other_guild_id, name: other_guild_name}

        log = capture_log(fn -> Consumer.handle_event({@event_name, guild, %WSState{}}) end)

        assert log =~ expected_log
      end
    end
  end

  # A /ping as Nostrum hands it to consumers: an application command
  # interaction (type 2) for a slash command (data type 1).
  defp ping_interaction do
    %Interaction{
      id: 1_300_000_000_000_000_001,
      application_id: @application_id,
      type: 2,
      token: "interaction-token",
      guild_id: 1_100_000_000_000_000_001,
      data: %ApplicationCommandInteractionData{name: "ping", type: 1},
      member: member(),
      user: %User{id: 80_351_110_224_678_912, username: "ada", global_name: "Ada"}
    }
  end

  defp stub_command_registration(result) do
    stub(Bot.DiscordApiMock, :bulk_overwrite_guild_commands, fn _app, _guild, _cmds -> result end)
    stub(Bot.DiscordApiMock, :bulk_overwrite_global_commands, fn _app, _cmds -> result end)
    :ok
  end

  # The log of a READY on which fetching the application gives `result`.
  defp ready_log_with_application(result) do
    bot_user = %User{username: "Janus", discriminator: "4821"}
    ready = ready_event(bot_user, [])

    stub(Bot.DiscordApiMock, :fetch_application, fn -> result end)
    capture_log(fn -> Consumer.handle_event({:READY, ready, %WSState{}}) end)
  end

  # The application as GET /applications/@me returns it, decoded with string
  # keys, set up as in production: a private bot owned by a team, with no
  # privileged intent and no install link. It also holds fields the log must
  # never show, such as the verify key and the owner.
  defp production_application do
    %{
      "id" => "1200000000000000001",
      "name" => "Janus",
      "description" => "",
      "verify_key" => "0f1e2d3c4b5a69788796a5b4c3d2e1f00f1e2d3c4b5a69788796a5b4c3d2e1f0",
      "bot_public" => false,
      "bot_require_code_grant" => false,
      "flags" => 0,
      "owner" => %{"id" => "1500000000000000001", "username" => "team1400000000000000001"},
      "team" => %{
        "id" => "1400000000000000001",
        "name" => "Janus team",
        "owner_user_id" => "1500000000000000002"
      }
    }
  end

  # Builds the READY event the way Nostrum hands it to consumers: the bot's
  # guilds are listed as unavailable until their own guild event arrives.
  defp ready_event(bot_user, guild_ids) do
    guilds = Enum.map(guild_ids, &%UnavailableGuild{id: &1, unavailable: true})

    %Ready{
      v: 10,
      user: bot_user,
      guilds: guilds,
      session_id: "session",
      shard: {0, 1},
      application: %PartialApplication{id: @application_id, flags: 0}
    }
  end

  # A form's submission (interaction type 5) goes to the form router, which
  # answers one it cannot route that the form no longer works.
  @tag :capture_log
  # Nostrum 0.11 hands the consumer every gateway event and no longer
  # ignores the ones it matches no clause for: the bot asks for the guilds
  # intent, which brings events it has no use for, such as a channel
  # created.
  test "ignores a gateway event it has no use for" do
    event = {:CHANNEL_CREATE, %Nostrum.Struct.Channel{id: 1_578_694_137_836_732_426}, %WSState{}}

    assert Consumer.handle_event(event) == :ok
  end

  test "hands a form's submission to the form router" do
    interaction = modal_submit_interaction("retired_form")
    expected_response = %{type: 4, data: %{content: "This form no longer works.", flags: 64}}
    test_pid = self()

    expect(Bot.DiscordApiMock, :create_interaction_response, fn received, response ->
      send(test_pid, {:answered, received, response})
      {:ok}
    end)

    Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})

    assert_received {:answered, ^interaction, ^expected_response}
  end

  # Discord IDs are snowflakes: unsigned 64-bit integers.
  defp snowflake, do: integer(1..0xFFFF_FFFF_FFFF_FFFF)
end
