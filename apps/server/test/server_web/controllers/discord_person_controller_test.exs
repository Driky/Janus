defmodule ServerWeb.DiscordPersonControllerTest do
  use ServerWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions
  import Server.SnowflakeFixture

  alias Server.Identity.Domain.DiscordServerId
  alias Server.Identity.Domain.DiscordUserId

  setup %{conn: conn}, do: {:ok, conn: put_api_token(conn, :bot)}

  @uuid_v7 ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/

  test "POST /api/persons/discord registers a Person on first sight and answers 201 with their ID",
       %{conn: conn} do
    discord_user_id = unique_snowflake()
    request = %{"discord_user_id" => discord_user_id, "display_name" => "Ada"}
    expected_status = 201

    conn = post_json(conn, request)

    assert %{"person_id" => person_id, "created" => true} = json_response(conn, expected_status)
    assert person_id =~ @uuid_v7
  end

  test "POST /api/persons/discord answers 200 with the same Person once the account is linked",
       %{conn: conn} do
    discord_user_id = unique_snowflake()
    request = %{"discord_user_id" => discord_user_id, "display_name" => "Ada"}
    expected_status = 200

    first = conn |> post_json(request) |> json_response(201)
    conn = post_json(conn, request)

    assert json_response(conn, expected_status) == %{
             "person_id" => first["person_id"],
             "created" => false,
             "roles" => []
           }
  end

  # The first request answers 201, the second 200.
  test "POST /api/persons/discord answers what the API spec describes, both times", %{conn: conn} do
    discord_user_id = unique_snowflake()
    request = %{"discord_user_id" => discord_user_id, "display_name" => "Ada"}
    operation_id = "resolveDiscordPerson"

    created = post_json(conn, request)
    found = post_json(conn, request)

    assert_operation_response(created, operation_id)
    assert_operation_response(found, operation_id)
  end

  # The bot reads the admin right from the interaction and sends it; the
  # role check answers with the role for the Discord server they act in.
  test "POST /api/persons/discord answers the Discord server admin role of a member with admin rights where they act",
       %{conn: conn} do
    discord_user_id = unique_snowflake()
    server = %{"discord_server_id" => "1100000000000000001", "administrator" => true}

    request = %{
      "discord_user_id" => discord_user_id,
      "display_name" => "Ada",
      "server" => server
    }

    expected_status = 201
    expected_roles = ["discord_server_admin"]
    operation_id = "resolveDiscordPerson"

    conn = post_json(conn, request)

    assert %{"roles" => ^expected_roles} = json_response(conn, expected_status)
    assert_operation_response(conn, operation_id)
  end

  # Discord states the member holds no admin rights there.
  test "POST /api/persons/discord answers no role to a member without admin rights where they act",
       %{conn: conn} do
    discord_user_id = unique_snowflake()
    server = %{"discord_server_id" => "1100000000000000001", "administrator" => false}

    request = %{
      "discord_user_id" => discord_user_id,
      "display_name" => "Ada",
      "server" => server
    }

    expected_status = 201
    expected_roles = []

    conn = post_json(conn, request)

    assert %{"roles" => ^expected_roles} = json_response(conn, expected_status)
  end

  # Only a Discord server is the bot's alone to state: any client may
  # resolve a Person without one.
  test "POST /api/persons/discord resolves the Person for a client other than the bot stating no Discord server",
       %{conn: conn} do
    discord_user_id = unique_snowflake()
    request = %{"discord_user_id" => discord_user_id, "display_name" => "Ada"}
    expected_status = 201

    conn = conn |> put_api_token(:web) |> post_json(request)

    assert %{"created" => true, "roles" => []} = json_response(conn, expected_status)
  end

  # Only the bot reads Discord interactions, so only its token may state
  # where a member acts and their admin rights there.
  test "POST /api/persons/discord answers 403 to a client other than the bot stating a Discord server",
       %{conn: conn} do
    server = %{"discord_server_id" => "1100000000000000001", "administrator" => true}

    request = %{
      "discord_user_id" => "80351110224678912",
      "display_name" => "Ada",
      "server" => server
    }

    expected_status = 403
    operation_id = "resolveDiscordPerson"

    conn = conn |> put_api_token(:web) |> post_json(request)

    assert json_response(conn, expected_status) == %{"errors" => %{"detail" => "Forbidden"}}
    assert_operation_response(conn, operation_id)
  end

  # A refused request must store nothing: the account is still unseen when
  # the bot resolves it next.
  test "POST /api/persons/discord registers no Person for a request it answers 403",
       %{conn: conn} do
    server = %{"discord_server_id" => "1100000000000000001", "administrator" => true}
    discord_user_id = unique_snowflake()

    refused_request = %{
      "discord_user_id" => discord_user_id,
      "display_name" => "Ada",
      "server" => server
    }

    bot_request = %{"discord_user_id" => discord_user_id, "display_name" => "Ada"}
    expected_status = 201

    conn |> put_api_token(:web) |> post_json(refused_request) |> json_response(403)
    conn = post_json(conn, bot_request)

    assert %{"created" => true} = json_response(conn, expected_status)
  end

  # The bot-only rule comes before the spec's: a client other than the bot
  # learns nothing from how the spec would read a Discord server it may
  # not state at all.
  test "POST /api/persons/discord answers 403 to a client other than the bot stating a malformed Discord server",
       %{conn: conn} do
    server = %{"discord_server_id" => "01100000000000000001"}

    request = %{
      "discord_user_id" => "80351110224678912",
      "display_name" => "Ada",
      "server" => server
    }

    expected_status = 403

    conn = conn |> put_api_token(:web) |> post_json(request)

    assert json_response(conn, expected_status) == %{"errors" => %{"detail" => "Forbidden"}}
  end

  describe "POST /api/persons/discord with a body the API spec refuses" do
    for {label, request, pointer} <- [
          {"a Discord user ID with a leading zero",
           %{"discord_user_id" => "080351110224678912", "display_name" => "Ada"},
           "/discord_user_id"},
          {"a Discord user ID over 64 bits",
           %{"discord_user_id" => "18446744073709551616", "display_name" => "Ada"},
           "/discord_user_id"},
          {"a Discord user ID sent as a number",
           %{"discord_user_id" => 80_351_110_224_678_912, "display_name" => "Ada"},
           "/discord_user_id"},
          {"an empty display name",
           %{"discord_user_id" => "80351110224678912", "display_name" => ""}, "/display_name"},
          {"a display name over 100 characters",
           %{
             "discord_user_id" => "80351110224678912",
             "display_name" => String.duplicate("a", 101)
           }, "/display_name"},
          {"no display name", %{"discord_user_id" => "80351110224678912"}, "/display_name"},
          {"a Discord server without admin rights",
           %{
             "discord_user_id" => "80351110224678912",
             "display_name" => "Ada",
             "server" => %{"discord_server_id" => "1100000000000000001"}
           }, "/server/administrator"},
          {"a null Discord server",
           %{"discord_user_id" => "80351110224678912", "display_name" => "Ada", "server" => nil},
           "/server"},
          {"a field the spec does not describe",
           %{
             "discord_user_id" => "80351110224678912",
             "display_name" => "Ada",
             "role" => "admin"
           }, "/role"}
        ] do
      test "answers 422 naming the field: #{label}", %{conn: conn} do
        request = unquote(Macro.escape(request))
        expected_status = 422
        expected_pointers = [unquote(pointer)]

        conn = post_json(conn, request)

        %{"errors" => %{"fields" => fields}} = json_response(conn, expected_status)
        assert Enum.map(fields, & &1["pointer"]) == expected_pointers
      end
    end

    # The spec's pattern refuses it, and its own message would show the
    # generated regular expression: the client reads the domain's rule.
    test "answers 422 with the domain's message for a Discord user ID that is not a snowflake",
         %{conn: conn} do
      request = %{"discord_user_id" => "080351110224678912", "display_name" => "Ada"}
      expected_status = 422
      {:error, {:invalid, domain_message}} = DiscordUserId.new(request["discord_user_id"])
      expected_fields = [%{"pointer" => "/discord_user_id", "message" => domain_message}]

      conn = post_json(conn, request)

      %{"errors" => %{"fields" => fields}} = json_response(conn, expected_status)
      assert fields == expected_fields
    end

    # As for the Discord user ID: the client reads the domain's rule, at
    # the pointer into the server object.
    test "answers 422 with the domain's message for a Discord server ID that is not a snowflake",
         %{conn: conn} do
      server = %{"discord_server_id" => "01100000000000000001", "administrator" => true}

      request = %{
        "discord_user_id" => "80351110224678912",
        "display_name" => "Ada",
        "server" => server
      }

      expected_status = 422
      {:error, {:invalid, domain_message}} = DiscordServerId.new(server["discord_server_id"])
      expected_fields = [%{"pointer" => "/server/discord_server_id", "message" => domain_message}]

      conn = post_json(conn, request)

      %{"errors" => %{"fields" => fields}} = json_response(conn, expected_status)
      assert fields == expected_fields
    end

    # The spec's pattern refuses it before the domain sees it.
    test "answers the 422 the API spec describes", %{conn: conn} do
      request = %{"discord_user_id" => "0", "display_name" => "Ada"}
      operation_id = "resolveDiscordPerson"

      conn = post_json(conn, request)

      assert_operation_response(conn, operation_id)
    end
  end

  # The spec bounds the length only; the domain drops the whitespace and
  # refuses what is left when it is empty.
  test "POST /api/persons/discord answers 422 naming a first-time display name that is only whitespace",
       %{conn: conn} do
    request = %{"discord_user_id" => "80351110224678912", "display_name" => "   "}
    expected_status = 422
    expected_pointers = ["/display_name"]

    conn = post_json(conn, request)

    %{"errors" => %{"fields" => fields}} = json_response(conn, expected_status)
    assert Enum.map(fields, & &1["pointer"]) == expected_pointers
  end

  # The display name only registers a Person, so a returning member gets
  # theirs whatever they send; only the spec's own bounds still refuse it.
  test "POST /api/persons/discord answers 200 with a linked account's Person for a whitespace display name",
       %{conn: conn} do
    discord_user_id = unique_snowflake()
    first_request = %{"discord_user_id" => discord_user_id, "display_name" => "Ada"}
    whitespace_request = %{"discord_user_id" => discord_user_id, "display_name" => "   "}
    expected_status = 200

    first = conn |> post_json(first_request) |> json_response(201)
    conn = post_json(conn, whitespace_request)

    assert json_response(conn, expected_status) == %{
             "person_id" => first["person_id"],
             "created" => false,
             "roles" => []
           }
  end

  # Plug.Parsers refuses a body that is not JSON before the controller runs,
  # and Phoenix renders its 400 with ErrorJSON.
  test "POST /api/persons/discord answers a malformed JSON body with the 400 the API spec describes",
       %{conn: conn} do
    malformed_json = ~s({"display_name": )
    expected_status = 400

    {_status, _headers, body} =
      assert_error_sent(expected_status, fn ->
        conn
        |> put_req_header("content-type", "application/json")
        |> post(~p"/api/persons/discord", malformed_json)
      end)

    assert_error_body_described(body, :post, "/api/persons/discord", expected_status)
  end

  # The one request body is a few short strings and a boolean, so
  # Plug.Parsers reads at most 64 KB of it and refuses the rest before
  # decoding anything, and Phoenix renders its 413 with ErrorJSON.
  test "POST /api/persons/discord answers a body over 64 KB with the 413 the API spec describes",
       %{conn: conn} do
    body_limit_bytes = 65_536
    expected_status = 413
    padding = String.duplicate("a", body_limit_bytes)
    request = %{"discord_user_id" => "80351110224678912", "display_name" => padding}

    {_status, _headers, body} =
      assert_error_sent(expected_status, fn -> post_json(conn, request) end)

    assert_error_body_described(body, :post, "/api/persons/discord", expected_status)
  end

  # As the clients send it: a JSON body, said to be one.
  defp post_json(conn, request) do
    conn
    |> put_req_header("content-type", "application/json")
    |> post(~p"/api/persons/discord", Jason.encode!(request))
  end
end
