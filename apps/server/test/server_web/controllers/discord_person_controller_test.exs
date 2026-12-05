defmodule ServerWeb.DiscordPersonControllerTest do
  use ServerWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions

  setup %{conn: conn}, do: {:ok, conn: put_api_token(conn, :bot)}

  @uuid_v7 ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/

  test "POST /api/persons/discord registers a Person on first sight and answers 201 with their ID",
       %{conn: conn} do
    request = %{"discord_user_id" => "80351110224678912", "display_name" => "Ada"}
    expected_status = 201

    conn = post(conn, ~p"/api/persons/discord", request)

    assert %{"person_id" => person_id, "created" => true} = json_response(conn, expected_status)
    assert person_id =~ @uuid_v7
  end

  test "POST /api/persons/discord answers 200 with the same Person once the account is linked",
       %{conn: conn} do
    request = %{"discord_user_id" => "80351110224678912", "display_name" => "Ada"}
    expected_status = 200

    first = conn |> post(~p"/api/persons/discord", request) |> json_response(201)
    conn = post(conn, ~p"/api/persons/discord", request)

    assert json_response(conn, expected_status) == %{
             "person_id" => first["person_id"],
             "created" => false
           }
  end

  # The first request answers 201, the second 200.
  test "POST /api/persons/discord answers what the API spec describes, both times", %{conn: conn} do
    request = %{"discord_user_id" => "80351110224678912", "display_name" => "Ada"}
    operation_id = "resolveDiscordPerson"

    created = post(conn, ~p"/api/persons/discord", request)
    found = post(conn, ~p"/api/persons/discord", request)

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

        conn = post(conn, ~p"/api/persons/discord", request)

        %{"errors" => %{"fields" => fields}} = json_response(conn, expected_status)
        assert Enum.map(fields, & &1["pointer"]) == expected_pointers
      end
    end
  end
end
