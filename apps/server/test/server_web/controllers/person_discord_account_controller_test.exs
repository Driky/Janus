defmodule ServerWeb.PersonDiscordAccountControllerTest do
  use ServerWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions
  import Server.SnowflakeFixture

  setup %{conn: conn}, do: {:ok, conn: put_api_token(conn, :bot)}

  @operation_id "getPersonDiscordAccount"

  # The bot makes a Person who declared interest follow the event's post
  # by mentioning their Discord account, and names a participant who
  # withdrew to the organizers, by their display name where it cannot
  # mention them; the domain events name the Person by PersonId alone.
  test "GET /api/persons/:person_id/discord-account answers the Discord user ID of the Person's Discord account and their display name",
       %{conn: conn} do
    discord_user_id = unique_snowflake()
    person_id = register_person!(discord_user_id)
    expected_body = %{"discord_user_id" => discord_user_id, "display_name" => "Ada"}

    conn = get(conn, account_path(person_id))

    assert json_response(conn, 200) == expected_body
    assert_operation_response(conn, @operation_id)
  end

  # A merge of two Persons (PersonsMerged) will leave one gone, while
  # domain events recorded before it keep its PersonId. The reason tells
  # this 404 apart from the one a server without the route answers, which
  # a client must not take for a Person gone.
  test "GET /api/persons/:person_id/discord-account answers 404 with the reason person_not_found when no Person has the PersonId",
       %{conn: conn} do
    person_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
    expected_body = %{"errors" => %{"detail" => "Not Found", "reason" => "person_not_found"}}

    conn = get(conn, account_path(person_id))

    assert json_response(conn, 404) == expected_body
    assert_operation_response(conn, @operation_id)
  end

  test "GET /api/persons/:person_id/discord-account answers the 422 the API spec describes, naming the PersonId, to one that is not a UUID",
       %{conn: conn} do
    person_id = "80351110224678912"
    expected_pointers = ["/person_id"]

    conn = get(conn, account_path(person_id))

    %{"errors" => %{"fields" => fields}} = json_response(conn, 422)
    assert Enum.map(fields, & &1["pointer"]) == expected_pointers
    assert_operation_response(conn, @operation_id)
  end

  defp account_path(person_id), do: "/api/persons/#{person_id}/discord-account"

  defp register_person!(discord_user_id) do
    {:ok, %{person: person}} =
      Server.Identity.resolve_discord_person(%{
        discord_user_id: discord_user_id,
        display_name: "Ada"
      })

    person.id.value
  end
end
