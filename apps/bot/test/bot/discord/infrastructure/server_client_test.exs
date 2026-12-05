defmodule Bot.Discord.Infrastructure.ServerClientTest do
  # Not async: the tests set the server's base URL in the application
  # environment, which the client reads.
  use ExUnit.Case, async: false

  alias Bot.Discord.Infrastructure.ServerClient

  setup do
    bypass = Bypass.open()
    Application.put_env(:bot, :server_base_url, "http://localhost:#{bypass.port}")
    on_exit(fn -> Application.delete_env(:bot, :server_base_url) end)
    {:ok, bypass: bypass}
  end

  test "returns the message the server answered to the ping", %{bypass: bypass} do
    ping_body = ~s({"message":"pong"})
    expected_message = "pong"

    Bypass.expect_once(bypass, "GET", "/api/ping", fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(200, ping_body)
    end)

    assert ServerClient.ping() == {:ok, expected_message}
  end

  @tag :capture_log
  test "reports a ping that fails as an error with the client's reason", %{bypass: bypass} do
    expected_reason = :unreachable

    Bypass.down(bypass)

    assert ServerClient.ping() == {:error, expected_reason}
  end
end
