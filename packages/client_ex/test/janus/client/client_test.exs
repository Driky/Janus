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

  test "gives up on a server that answers after the timeout", %{
    bypass: bypass,
    base_url: base_url
  } do
    timeout_ms = 100
    answer_delay_ms = 1_000
    expected_reason = :timeout

    Bypass.stub(bypass, "GET", "/api/ping", fn conn ->
      Process.sleep(answer_delay_ms)
      Plug.Conn.resp(conn, 200, ~s({"message":"pong"}))
    end)

    assert {:error, %Error{reason: ^expected_reason}} =
             Operations.ping(base_url: base_url, timeout: timeout_ms)

    # The client closed the connection while the handler was still waiting,
    # so Cowboy shut the handler down, which Bypass would otherwise report as
    # this test failing.
    Bypass.pass(bypass)
  end
end
