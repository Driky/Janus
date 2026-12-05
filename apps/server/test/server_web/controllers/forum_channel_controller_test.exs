defmodule ServerWeb.ForumChannelControllerTest do
  use ServerWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions

  setup %{conn: conn}, do: {:ok, conn: put_api_token(conn, :bot)}

  @operation_id "setForumChannel"

  test "PUT /api/discord-servers/:id/forum-channel answers 200 with the server's forum channel, as the API spec describes",
       %{conn: conn} do
    discord_server_id = "1100000000000000001"
    request = %{"forum_channel_id" => "1578694137836732426"}
    expected_status = 200

    expected_body = %{
      "discord_server_id" => discord_server_id,
      "forum_channel_id" => request["forum_channel_id"]
    }

    conn = put_json(conn, discord_server_id, request)

    assert json_response(conn, expected_status) == expected_body
    assert_operation_response(conn, @operation_id)
  end

  # As the bot sends it: a JSON body, said to be one.
  defp put_json(conn, discord_server_id, request) do
    conn
    |> put_req_header("content-type", "application/json")
    |> put(~p"/api/discord-servers/#{discord_server_id}/forum-channel", Jason.encode!(request))
  end
end
