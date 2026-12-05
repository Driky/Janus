defmodule ServerWeb.RequireBotForDiscordServerTest do
  use ServerWeb.ConnCase, async: true

  alias ServerWeb.RequireBotForDiscordServer

  @server %{"discord_server_id" => "1100000000000000001", "administrator" => true}

  # The plug reads the body as Plug.Parsers leaves it, with string keys,
  # and the client RequireApiToken assigned.
  defp conn_with(client, body_params) do
    build_conn(:post, "/api/persons/discord")
    |> Map.put(:body_params, body_params)
    |> assign(:api_client, client)
  end

  for {label, client, body_params} <- [
        {"the bot stating a Discord server", :bot,
         %{"discord_user_id" => "80351110224678912", "server" => @server}},
        {"another client stating none", :web, %{"discord_user_id" => "80351110224678912"}}
      ] do
    test "lets through #{label}" do
      conn = conn_with(unquote(client), unquote(Macro.escape(body_params)))

      refute RequireBotForDiscordServer.call(conn, []).halted
    end
  end

  # Only the bot reads Discord interactions, so only its token may state
  # where a member acts and their admin rights there.
  test "refuses a client other than the bot stating a Discord server with 403 and the error body" do
    body_params = %{"discord_user_id" => "80351110224678912", "server" => @server}
    expected_status = 403
    expected_body = %{"errors" => %{"detail" => "Forbidden"}}

    conn = RequireBotForDiscordServer.call(conn_with(:web, body_params), [])

    assert conn.halted
    assert json_response(conn, expected_status) == expected_body
  end
end
