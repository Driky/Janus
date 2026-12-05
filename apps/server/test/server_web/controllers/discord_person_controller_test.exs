defmodule ServerWeb.DiscordPersonControllerTest do
  use ServerWeb.ConnCase, async: true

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
end
