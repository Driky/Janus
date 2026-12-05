defmodule Janus.Client.ClientTest do
  # Each test runs its own Bypass server on a free port, so they run in
  # parallel.
  use ExUnit.Case, async: true

  alias Janus.Client.Error
  alias Janus.Client.Operations
  alias Janus.Client.PingResponse

  setup do
    bypass = Bypass.open()
    {:ok, bypass: bypass, base_url: "http://localhost:#{bypass.port}"}
  end

  test "returns the server's answer as the operation's response struct", %{
    bypass: bypass,
    base_url: base_url
  } do
    ping_body = ~s({"message":"pong"})
    expected_response = %PingResponse{message: "pong"}

    Bypass.expect_once(bypass, "GET", "/api/ping", fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(200, ping_body)
    end)

    assert Operations.ping(base_url: base_url) == {:ok, expected_response}
  end

  test "refuses to send a request without a base URL" do
    expected_reason = :missing_base_url

    assert {:error, %Error{reason: ^expected_reason}} = Operations.ping([])
  end

  test "reports a server that refuses the connection as unreachable", %{
    bypass: bypass,
    base_url: base_url
  } do
    expected_reason = :unreachable

    Bypass.down(bypass)

    assert {:error, %Error{reason: ^expected_reason}} = Operations.ping(base_url: base_url)
  end
end
