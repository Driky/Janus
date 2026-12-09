defmodule Bot.Discord.Infrastructure.ConsumerSetupTest do
  # Not async, like the consumer's other tests: the consumer reads the
  # application environment.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  import Bot.Test.Interactions,
    only: [member: 0, stub_guild_owned_by_member: 0, stub_guild_without_admin_rights: 0]

  import Bot.Test.Mailbox
  import Mox

  alias Bot.Discord.Domain.DiscordMember
  alias Bot.Discord.Domain.ForumSetup
  alias Bot.Discord.Infrastructure.Consumer
  alias Nostrum.Error.ApiError
  alias Nostrum.Struct.ApplicationCommandInteractionData
  alias Nostrum.Struct.ApplicationCommandInteractionDataOption
  alias Nostrum.Struct.ApplicationCommandInteractionDataResolved
  alias Nostrum.Struct.Channel
  alias Nostrum.Struct.Interaction
  alias Nostrum.Struct.User
  alias Nostrum.Struct.WSState

  setup :set_mox_private
  setup :verify_on_exit!

  # Every interaction in a guild reads the acting member's admin rights
  # there, and only a Discord server admin may set up the forum: the tests about
  # something else find Ada owning the guild.
  setup do
    stub_guild_owned_by_member()
  end

  @guild_id 1_100_000_000_000_000_001
  @forum_id 1_578_694_137_836_732_426
  @bot_user_id 1_578_564_390_074_974_320
  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @post_id "1578694137836750001"

  # Discord's channel types for a text channel and a forum.
  @text_channel 0
  @forum_channel 15

  # Every interaction resolves the acting member's Person first; the tests
  # about something else find one already registered.
  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    :ok
  end

  describe "on a /setup interaction" do
    # Discord's 3 seconds run until the deferral, so the Person is resolved
    # after it, before the forum is locked; the reply comes last.
    test "acknowledges it privately, resolves the acting Person, locks and saves the forum, then edits the reply and ends done" do
      interaction = setup_interaction(@forum_channel)

      expected_member = %DiscordMember{
        user_id: "80351110224678912",
        display_name: "Ada",
        server_id: "1100000000000000001",
        discord_server_admin?: true
      }

      expected_edit = %{
        content: ForumSetup.reply({:locked, Integer.to_string(@forum_id), @post_id})
      }

      expected_calls = [
        {:deferred, %{type: 5, data: %{flags: 64}}},
        {:resolved, expected_member},
        {:saved, expected_member, "1578694137836732426"},
        {:edited, expected_edit}
      ]

      test_pid = self()

      stub(Bot.DiscordApiMock, :create_interaction_response, fn ^interaction, response ->
        send(test_pid, {:deferred, response})
        {:ok}
      end)

      expect(Bot.ServerMock, :resolve_person, fn member ->
        send(test_pid, {:resolved, member})
        {:ok, %{person_id: @person_id, created?: false, roles: []}}
      end)

      stub_forum_lock()

      expect(Bot.ServerMock, :set_forum_channel, fn member, forum_id ->
        send(test_pid, {:saved, member, forum_id})
        :ok
      end)

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn ^interaction, edit ->
        send(test_pid, {:edited, edit})
        {:ok, %{}}
      end)

      ended = Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})

      assert received_in_order(length(expected_calls)) == expected_calls
      assert ended == :done
    end

    # Once the response is deferred, Discord shows the bot thinking until it
    # is edited, so a bug in the setup or a port must not leave it there.
    for {label, failing_save} <- [
          {"raises", quote(do: fn _member, _forum -> raise ArgumentError, "bad save" end)},
          {"exits", quote(do: fn _member, _forum -> exit(:bad_save) end)},
          {"throws", quote(do: fn _member, _forum -> throw(:bad_save) end)}
        ] do
      test "edits the reply into the crash reply, logs the crash and ends refused as crashed when the setup #{label}" do
        interaction = setup_interaction(@forum_channel)
        expected_edit = %{content: ForumSetup.reply(:crashed)}

        expected_line =
          "[error] The setup for the /setup interaction 1300000000000000003 crashed: "

        stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)
        stub_forum_lock()
        expect(Bot.ServerMock, :set_forum_channel, unquote(failing_save))

        expect(Bot.DiscordApiMock, :edit_interaction_response, fn
          ^interaction, ^expected_edit -> {:ok, %{}}
        end)

        {ended, log} =
          with_log(fn ->
            Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
          end)

        assert log =~ expected_line
        assert ended == {:refused, :crashed}
      end
    end
  end

  # The member's admin rights come from the acting Person step, read once;
  # without them nothing on the forum or the server's save is expected, so
  # touching either fails the test.
  test "replies that only Discord server admins can run /setup to a member without admin rights, touching nothing, and ends refused" do
    interaction = setup_interaction(@forum_channel)

    expected_edit = %{
      content: ForumSetup.reply({:not_discord_server_admin, Integer.to_string(@forum_id)})
    }

    stub_guild_without_admin_rights()
    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn
      ^interaction, ^expected_edit -> {:ok, %{}}
    end)

    {ended, _log} =
      with_log(fn -> Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}}) end)

    assert ended == {:refused, :not_discord_server_admin}
  end

  # The acting Person step logs its own crash and gives no member to set
  # up the forum for; the deferred response is still edited. Nothing on
  # the forum or the server's save is expected, so touching either fails
  # the test.
  test "edits the reply into the crash reply, touching nothing, when resolving the acting Person crashes" do
    interaction = setup_interaction(@forum_channel)
    expected_edit = %{content: ForumSetup.reply(:crashed)}

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)
    stub(Bot.ServerMock, :resolve_person, fn _member -> raise ArgumentError, "bad port" end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn
      ^interaction, ^expected_edit -> {:ok, %{}}
    end)

    capture_log(fn -> Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}}) end)
  end

  # The reply to the member says what to do; the log keeps what Discord said,
  # for a refusal the reply does not detail.
  test "logs a setup Discord refused as a warning with Discord's error" do
    interaction = setup_interaction(@forum_channel)
    refusal = %ApiError{status_code: 400, response: %{code: 50_035, message: "Invalid Form Body"}}

    expected_line =
      "[warning] Setting up forum 1578694137836732426 for the /setup interaction " <>
        "1300000000000000003 failed: {:discord_refused, \"1578694137836732426\", :tags, " <>
        inspect(refusal)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)
    stub_forum_lock()
    stub(Bot.DiscordApiMock, :modify_channel, fn _forum, _changes -> {:error, refusal} end)
    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _ -> {:ok, %{}} end)

    log =
      capture_log(fn -> Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}}) end)

    assert log =~ expected_line
  end

  # The forum is saved by then; the reply names the permission to grant,
  # and the log keeps what Discord said.
  test "logs a Start here post Discord refused as a warning with Discord's error" do
    interaction = setup_interaction(@forum_channel)
    refusal = %ApiError{status_code: 400, response: %{code: 50_035, message: "Invalid Form Body"}}

    expected_line =
      "[warning] Setting up forum 1578694137836732426 for the /setup interaction " <>
        "1300000000000000003 failed: {:start_here_failed, \"1578694137836732426\", " <>
        ":create, " <> inspect(refusal)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)
    stub_forum_lock()
    stub(Bot.ServerMock, :set_forum_channel, fn _member, _forum -> :ok end)
    stub(Bot.DiscordApiMock, :create_forum_thread, fn _forum, _thread -> {:error, refusal} end)
    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _ -> {:ok, %{}} end)

    log =
      capture_log(fn -> Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}}) end)

    assert log =~ expected_line
  end

  # The channel type comes from the interaction's resolved channel, which
  # Discord fills in for the option. Nothing on the forum or the server is
  # expected, so touching either fails the test.
  test "replies that a picked text channel is not a forum, touching nothing" do
    interaction = setup_interaction(@text_channel)
    expected_edit = %{content: ForumSetup.reply({:not_a_forum, Integer.to_string(@forum_id)})}

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn
      ^interaction, ^expected_edit -> {:ok, %{}}
    end)

    capture_log(fn -> Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}}) end)
  end

  # Nostrum returns {:ok, body} for a 200, which Discord sends instead of
  # its usual 204 when asked for the created response.
  test "goes on to set up the forum when the acknowledgement comes back with a body" do
    interaction = setup_interaction(@forum_channel)
    acknowledgement_body = %{"type" => 5}

    expected_edit = %{
      content: ForumSetup.reply({:locked, Integer.to_string(@forum_id), @post_id})
    }

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ ->
      {:ok, acknowledgement_body}
    end)

    stub_forum_lock()
    expect(Bot.ServerMock, :set_forum_channel, fn _member, _forum -> :ok end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn
      ^interaction, ^expected_edit -> {:ok, %{}}
    end)

    Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
  end

  # Discord refuses a response that comes too late (10062 Unknown
  # interaction), and there is then no response to edit. No expectation is
  # set on the server, the forum or editing, so any of them fails the test.
  test "logs a refused acknowledgement of /setup and goes no further" do
    interaction = setup_interaction(@forum_channel)

    refusal = %ApiError{
      status_code: 404,
      response: %{code: 10_062, message: "Unknown interaction"}
    }

    expected_line = "[error] Could not acknowledge the /setup interaction 1300000000000000003: "

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ ->
      {:error, refusal}
    end)

    log =
      capture_log(fn -> Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}}) end)

    assert log =~ expected_line
  end

  # For example once the interaction's token has expired, 15 minutes after
  # the command.
  test "logs a refused edit of the /setup reply and ends done with its answer failed" do
    interaction = setup_interaction(@forum_channel)

    refusal = %ApiError{
      status_code: 401,
      response: %{code: 50_027, message: "Invalid Webhook Token"}
    }

    expected_line =
      "[error] Could not edit the response to the /setup interaction 1300000000000000003: "

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)
    stub_forum_lock()
    stub(Bot.ServerMock, :set_forum_channel, fn _member, _forum -> :ok end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _ ->
      {:error, refusal}
    end)

    {ended, log} =
      with_log(fn -> Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}}) end)

    assert log =~ expected_line
    assert ended == {:answer_failed, :done}
  end

  # An exit is not Discord refusing: the edit may have reached it, and the
  # forum was set up.
  test "logs an edit of the response that crashes and ends done, with whether its answer arrived unknown" do
    interaction = setup_interaction(@forum_channel)

    expected_line =
      "[error] The call to Discord that edits the response to the /setup interaction " <>
        "1300000000000000003 crashed, so whether Discord got it is unknown: ** (exit) time out"

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)
    stub_forum_lock()
    stub(Bot.ServerMock, :set_forum_channel, fn _member, _forum -> :ok end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _ ->
      exit(:timeout)
    end)

    {ended, log} =
      with_log(fn -> Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}}) end)

    assert log =~ expected_line
    refute log =~ "The handler of"
    assert ended == {:answer_unknown, :done}
  end

  # Discord's answers to the lock's calls, and to those that post the
  # Start here post, for a forum with nothing set but the Start here tag,
  # and no post.
  defp stub_forum_lock do
    start_here_tag = %{
      "id" => "1578694137836731007",
      "name" => "Start here",
      "moderated" => false,
      "emoji_id" => nil,
      "emoji_name" => nil
    }

    channel = %{
      "id" => Integer.to_string(@forum_id),
      "type" => @forum_channel,
      "guild_id" => Integer.to_string(@guild_id),
      "flags" => 0,
      "permission_overwrites" => [],
      "available_tags" => [start_here_tag]
    }

    stub(Bot.DiscordApiMock, :list_active_guild_threads, fn @guild_id ->
      {:ok, %{"threads" => [], "members" => []}}
    end)

    stub(Bot.DiscordApiMock, :list_public_archived_threads, fn @forum_id, nil ->
      {:ok, %{"threads" => [], "members" => [], "has_more" => false}}
    end)

    stub(Bot.DiscordApiMock, :create_forum_thread, fn @forum_id, _thread ->
      {:ok, %{"id" => @post_id}}
    end)

    stub(Bot.DiscordApiMock, :modify_channel, fn _channel, _changes -> {:ok, %Channel{}} end)

    stub(Bot.DiscordApiMock, :fetch_channel, fn @forum_id -> {:ok, channel} end)
    stub(Bot.DiscordApiMock, :bot_user_id, fn -> @bot_user_id end)
    stub(Bot.DiscordApiMock, :edit_channel_permissions, fn @forum_id, _id, _info -> {:ok} end)
  end

  # A /setup as Nostrum hands it to consumers: an application command
  # interaction (type 2) for a slash command (data type 1), whose forum
  # option (a channel, type 7) Discord resolved to a channel of
  # `channel_type`.
  defp setup_interaction(channel_type) do
    %Interaction{
      id: 1_300_000_000_000_000_003,
      application_id: 1_200_000_000_000_000_001,
      type: 2,
      token: "setup-interaction-token",
      guild_id: @guild_id,
      data: %ApplicationCommandInteractionData{
        name: "setup",
        type: 1,
        options: [
          %ApplicationCommandInteractionDataOption{name: "forum", type: 7, value: @forum_id}
        ],
        resolved: %ApplicationCommandInteractionDataResolved{
          channels: %{@forum_id => %Channel{id: @forum_id, name: "events", type: channel_type}}
        }
      },
      member: member(),
      user: %User{id: 80_351_110_224_678_912, username: "ada", global_name: "Ada"}
    }
  end
end
