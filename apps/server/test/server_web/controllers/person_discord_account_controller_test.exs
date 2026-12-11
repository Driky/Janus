defmodule ServerWeb.PersonDiscordAccountControllerTest do
  use ServerWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions
  import Server.SnowflakeFixture

  setup %{conn: conn}, do: {:ok, conn: put_api_token(conn, :bot)}

  @operation_id "getPersonDiscordAccount"

  # The bot makes a Person who declared interest follow the event's post
  # by mentioning their Discord account; InterestDeclared names the Person
  # by PersonId alone.
  test "GET /api/persons/:person_id/discord-account answers the Discord user ID of the Person's Discord account",
       %{conn: conn} do
    discord_user_id = unique_snowflake()
    person_id = register_person!(discord_user_id)
    expected_body = %{"discord_user_id" => discord_user_id}

    conn = get(conn, account_path(person_id))

    assert json_response(conn, 200) == expected_body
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
