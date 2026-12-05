defmodule ServerWeb.DiscordPersonControllerTest do
  use ServerWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions

  setup %{conn: conn}, do: {:ok, conn: put_api_token(conn, :bot)}

  @uuid_v7 ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/

  test "POST /api/persons/discord registers a Person on first sight and answers 201 with their ID",
       %{conn: conn} do
    request = %{"discord_user_id" => "80351110224678912", "display_name" => "Ada"}
    expected_status = 201

    conn = post_json(conn, request)

    assert %{"person_id" => person_id, "created" => true} = json_response(conn, expected_status)
    assert person_id =~ @uuid_v7
  end

  test "POST /api/persons/discord answers 200 with the same Person once the account is linked",
       %{conn: conn} do
    request = %{"discord_user_id" => "80351110224678912", "display_name" => "Ada"}
    expected_status = 200

    first = conn |> post_json(request) |> json_response(201)
    conn = post_json(conn, request)

    assert json_response(conn, expected_status) == %{
             "person_id" => first["person_id"],
             "created" => false
           }
  end

  # The first request answers 201, the second 200.
  test "POST /api/persons/discord answers what the API spec describes, both times", %{conn: conn} do
    request = %{"discord_user_id" => "80351110224678912", "display_name" => "Ada"}
    operation_id = "resolveDiscordPerson"

    created = post_json(conn, request)
    found = post_json(conn, request)

    assert_operation_response(created, operation_id)
    assert_operation_response(found, operation_id)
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
  test "POST /api/persons/discord answers 422 naming the display name when it is only whitespace",
       %{conn: conn} do
    request = %{"discord_user_id" => "80351110224678912", "display_name" => "   "}
    expected_status = 422
    expected_pointers = ["/display_name"]

    conn = post_json(conn, request)

    %{"errors" => %{"fields" => fields}} = json_response(conn, expected_status)
    assert Enum.map(fields, & &1["pointer"]) == expected_pointers
  end

  # Plug.Parsers refuses a body that is not JSON before the controller runs,
  # and Phoenix renders its 400 with ErrorJSON.
  test "POST /api/persons/discord answers a malformed JSON body with the 400 the API spec describes",
       %{conn: conn} do
    malformed_json = ~s({"display_name": )
    expected_status = 400
    spec = ServerWeb.ApiSpec.spec()

    {_status, _headers, body} =
      assert_error_sent(expected_status, fn ->
        conn
        |> put_req_header("content-type", "application/json")
        |> post(~p"/api/persons/discord", malformed_json)
      end)

    response = spec.paths["/api/persons/discord"].post.responses[expected_status]

    %OpenApiSpex.Reference{"$ref": "#/components/schemas/" <> schema_title} =
      response.content["application/json"].schema

    assert_schema(Jason.decode!(body), schema_title, spec)
  end

  # The one request body is two short strings, so Plug.Parsers reads at
  # most 64 KB of it and refuses the rest before decoding anything.
  test "POST /api/persons/discord answers a body over 64 KB with 413", %{conn: conn} do
    body_limit_bytes = 65_536
    expected_status = 413
    padding = String.duplicate("a", body_limit_bytes)
    request = %{"discord_user_id" => "80351110224678912", "display_name" => padding}

    assert_error_sent(expected_status, fn -> post_json(conn, request) end)
  end

  # Phoenix renders the 413 of Plug.Parsers with ErrorJSON.
  test "POST /api/persons/discord answers a body over 64 KB with the 413 the API spec describes",
       %{conn: conn} do
    body_limit_bytes = 65_536
    expected_status = 413
    padding = String.duplicate("a", body_limit_bytes)
    request = %{"discord_user_id" => "80351110224678912", "display_name" => padding}
    spec = ServerWeb.ApiSpec.spec()

    {_status, _headers, body} =
      assert_error_sent(expected_status, fn -> post_json(conn, request) end)

    response = spec.paths["/api/persons/discord"].post.responses[expected_status]

    %OpenApiSpex.Reference{"$ref": "#/components/schemas/" <> schema_title} =
      response.content["application/json"].schema

    assert_schema(Jason.decode!(body), schema_title, spec)
  end

  # As the clients send it: a JSON body, said to be one.
  defp post_json(conn, request) do
    conn
    |> put_req_header("content-type", "application/json")
    |> post(~p"/api/persons/discord", Jason.encode!(request))
  end
end
