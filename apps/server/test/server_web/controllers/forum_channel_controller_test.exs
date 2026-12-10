defmodule ServerWeb.ForumChannelControllerTest do
  use ServerWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions
  import Server.SnowflakeFixture

  alias Server.DiscordIntegration.Domain.ChannelId
  alias Server.DiscordIntegration.Domain.DiscordServerId
  alias Server.DiscordIntegration.Infrastructure.ServerSettingsRecord

  # The tests about something else send the member as a Discord server
  # admin of the Discord server discord_server_id, both IDs fresh, so no
  # other test writes their rows.
  setup %{conn: conn} do
    discord_server_id = unique_snowflake()
    discord_user_id = unique_snowflake()

    {:ok,
     conn: put_api_token(conn, :bot),
     discord_server_id: discord_server_id,
     discord_user_id: discord_user_id,
     admin: admin_member(discord_server_id, discord_user_id)}
  end

  @operation_id "setForumChannel"

  test "PUT /api/discord-servers/:id/forum-channel answers 200 with the server's forum channel, as the API spec describes",
       %{conn: conn, admin: admin, discord_server_id: discord_server_id} do
    request = %{"forum_channel_id" => "1578694137836732426"}
    expected_status = 200

    expected_body = %{
      "discord_server_id" => discord_server_id,
      "forum_channel_id" => request["forum_channel_id"]
    }

    conn = put_json(conn, admin, discord_server_id, request)

    assert json_response(conn, expected_status) == expected_body
    assert_operation_response(conn, @operation_id)
  end

  # Only a Discord server admin of the Discord server may pick its forum: the
  # role check of the Identity context decides, from the admin rights the bot
  # read from Discord.
  test "PUT /api/discord-servers/:id/forum-channel answers 403 to a member who is no Discord server admin there, saving nothing",
       %{
         conn: conn,
         admin: admin,
         discord_server_id: discord_server_id,
         discord_user_id: discord_user_id
       } do
    request = %{
      "forum_channel_id" => "1578694137836732426",
      "discord_user_id" => discord_user_id,
      "display_name" => "Ada",
      "server" => %{"discord_server_id" => discord_server_id, "administrator" => false}
    }

    expected_status = 403

    conn = put_json(conn, admin, discord_server_id, request)

    assert json_response(conn, expected_status) == %{"errors" => %{"detail" => "Forbidden"}}
    assert_operation_response(conn, @operation_id)
    refute Server.Repo.exists?(ServerSettingsRecord)
  end

  # Admin rights hold in the Discord server they were read in only: an
  # Discord server admin of one Discord server cannot pick the forum of another.
  test "PUT /api/discord-servers/:id/forum-channel answers 403 to a Discord server admin of another Discord server, saving nothing",
       %{conn: conn, admin: admin, discord_server_id: discord_server_id} do
    other_discord_server_id = "1100000000000000002"

    request = %{
      "forum_channel_id" => "1578694137836732426",
      "server" => %{"discord_server_id" => other_discord_server_id, "administrator" => true}
    }

    expected_status = 403

    conn = put_json(conn, admin, discord_server_id, request)

    assert json_response(conn, expected_status) == %{"errors" => %{"detail" => "Forbidden"}}
    refute Server.Repo.exists?(ServerSettingsRecord)
  end

  # Only the bot reads Discord interactions, so only its token may state
  # where a member acts and their admin rights there.
  test "PUT /api/discord-servers/:id/forum-channel answers 403 to a client other than the bot, saving nothing",
       %{conn: conn, admin: admin, discord_server_id: discord_server_id} do
    request = %{"forum_channel_id" => "1578694137836732426"}
    expected_status = 403

    conn = conn |> put_api_token(:web) |> put_json(admin, discord_server_id, request)

    assert json_response(conn, expected_status) == %{"errors" => %{"detail" => "Forbidden"}}
    assert_operation_response(conn, @operation_id)
    refute Server.Repo.exists?(ServerSettingsRecord)
  end

  # Setup only exists inside a Discord server, so the request must say
  # which one the member acts in.
  test "PUT /api/discord-servers/:id/forum-channel answers the 422 the API spec describes to a request stating no Discord server",
       %{conn: conn} do
    discord_server_id = "1100000000000000001"

    body = %{
      "forum_channel_id" => "1578694137836732426",
      "discord_user_id" => "80351110224678912",
      "display_name" => "Ada"
    }

    expected_status = 422
    expected_pointers = ["/server"]

    conn = put_body(conn, discord_server_id, body)

    %{"errors" => %{"fields" => fields}} = json_response(conn, expected_status)
    assert Enum.map(fields, & &1["pointer"]) == expected_pointers
    assert_operation_response(conn, @operation_id)
  end

  describe "PUT /api/discord-servers/:id/forum-channel with a request the API spec refuses" do
    for {label, discord_server_id, request, pointer} <- [
          {"a forum channel ID with a leading zero", "1100000000000000001",
           %{"forum_channel_id" => "01578694137836732426"}, "/forum_channel_id"},
          {"a forum channel ID over 64 bits", "1100000000000000001",
           %{"forum_channel_id" => "18446744073709551616"}, "/forum_channel_id"},
          {"a forum channel ID sent as a number", "1100000000000000001",
           %{"forum_channel_id" => 1_578_694_137_836_732_426}, "/forum_channel_id"},
          {"no forum channel ID", "1100000000000000001", %{}, "/forum_channel_id"},
          {"a field the spec does not describe", "1100000000000000001",
           %{"forum_channel_id" => "1578694137836732426", "notice_channel_id" => "1"},
           "/notice_channel_id"},
          {"a Discord server ID with a leading zero", "01100000000000000001",
           %{"forum_channel_id" => "1578694137836732426"}, "/discord_server_id"},
          {"a Discord server ID that is not a number", "my-server",
           %{"forum_channel_id" => "1578694137836732426"}, "/discord_server_id"}
        ] do
      test "answers the 422 the API spec describes, naming the field: #{label}", %{
        conn: conn,
        admin: admin
      } do
        discord_server_id = unquote(discord_server_id)
        request = unquote(Macro.escape(request))
        expected_status = 422
        expected_pointers = [unquote(pointer)]

        conn = put_json(conn, admin, discord_server_id, request)

        %{"errors" => %{"fields" => fields}} = json_response(conn, expected_status)
        assert Enum.map(fields, & &1["pointer"]) == expected_pointers
        assert_operation_response(conn, @operation_id)
      end
    end
  end

  # The spec's pattern refuses them, and its own message would show the
  # generated regular expression: the client reads the domain's rule.
  for {label, discord_server_id, forum_channel_id, pointer, value_object} <- [
        {"forum channel ID", "1100000000000000001", "01578694137836732426", "/forum_channel_id",
         ChannelId},
        {"Discord server ID", "01100000000000000001", "1578694137836732426", "/discord_server_id",
         DiscordServerId}
      ] do
    test "PUT /api/discord-servers/:id/forum-channel answers 422 with the domain's message for a #{label} that is not a snowflake",
         %{conn: conn, admin: admin} do
      request = %{"forum_channel_id" => unquote(forum_channel_id)}
      expected_status = 422

      expected_fields = [
        %{"pointer" => unquote(pointer), "message" => unquote(value_object).rule()}
      ]

      conn = put_json(conn, admin, unquote(discord_server_id), request)

      %{"errors" => %{"fields" => fields}} = json_response(conn, expected_status)
      assert fields == expected_fields
    end
  end

  # The spec's pattern lets a valid ID followed by a final newline through
  # (see Snowflake.pattern/0); the domain refuses it with the same 422. The
  # path names the Discord server the member is Discord server admin of,
  # followed by the row's ending, so only the newline is wrong.
  for {label, discord_server_id_ending, forum_channel_id, pointer, value_object} <- [
        {"forum channel ID", "", "1578694137836732426\n", "/forum_channel_id", ChannelId},
        {"Discord server ID", "\n", "1578694137836732426", "/discord_server_id", DiscordServerId}
      ] do
    test "PUT /api/discord-servers/:id/forum-channel answers 422 naming a #{label} with a final newline",
         %{conn: conn, admin: admin, discord_server_id: discord_server_id} do
      path_discord_server_id = discord_server_id <> unquote(discord_server_id_ending)
      request = %{"forum_channel_id" => unquote(forum_channel_id)}
      expected_status = 422

      expected_fields = [
        %{"pointer" => unquote(pointer), "message" => unquote(value_object).rule()}
      ]

      conn = put_json(conn, admin, path_discord_server_id, request)

      %{"errors" => %{"fields" => fields}} = json_response(conn, expected_status)
      assert fields == expected_fields
    end
  end

  # The member is resolved as POST /api/persons/discord resolves them, so
  # the Identity context's rules the spec cannot say come back as its 422.
  test "PUT /api/discord-servers/:id/forum-channel answers 422 naming the display name of a new member that is only whitespace, saving nothing",
       %{conn: conn, admin: admin, discord_server_id: discord_server_id} do
    request = %{"forum_channel_id" => "1578694137836732426", "display_name" => "   "}
    expected_status = 422
    expected_pointers = ["/display_name"]

    conn = put_json(conn, admin, discord_server_id, request)

    %{"errors" => %{"fields" => fields}} = json_response(conn, expected_status)
    assert Enum.map(fields, & &1["pointer"]) == expected_pointers
    refute Server.Repo.exists?(ServerSettingsRecord)
  end

  # Plug.Parsers refuses a body that is not JSON before the controller runs,
  # and Phoenix renders its 400 with ErrorJSON.
  test "PUT /api/discord-servers/:id/forum-channel answers a malformed JSON body with the 400 the API spec describes",
       %{conn: conn} do
    malformed_json = ~s({"forum_channel_id": )
    expected_status = 400

    {_status, _headers, body} =
      assert_error_sent(expected_status, fn ->
        conn
        |> put_req_header("content-type", "application/json")
        |> put(~p"/api/discord-servers/1100000000000000001/forum-channel", malformed_json)
      end)

    assert_error_body_described(
      body,
      :put,
      "/api/discord-servers/{discord_server_id}/forum-channel",
      expected_status
    )
  end

  # As the bot sends it: a JSON body, said to be one, for `admin`, a member
  # as admin_member/2 gives one; a request's own fields win.
  defp put_json(conn, admin, discord_server_id, request),
    do: put_body(conn, discord_server_id, Map.merge(admin, request))

  # As put_json/3, with `body` as it is.
  defp put_body(conn, discord_server_id, body) do
    conn
    |> put_req_header("content-type", "application/json")
    |> put(~p"/api/discord-servers/#{discord_server_id}/forum-channel", Jason.encode!(body))
  end

  # The member with the Discord user ID, as the request states them: a
  # Discord server admin of the Discord server.
  defp admin_member(discord_server_id, discord_user_id) do
    %{
      "discord_user_id" => discord_user_id,
      "display_name" => "Ada",
      "server" => %{"discord_server_id" => discord_server_id, "administrator" => true}
    }
  end
end
