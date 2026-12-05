defmodule ServerWeb.RequireApiTokenTest do
  use ServerWeb.ConnCase, async: true

  import ExUnit.CaptureLog
  import OpenApiSpex.TestAssertions

  # Every refusal logs a warning; the tests that check it capture it themselves.
  @moduletag :capture_log

  test "refuses an API request without a token with 401 and the error body", %{conn: conn} do
    expected_status = 401
    expected_body = %{"errors" => %{"detail" => "Unauthorized"}}

    conn = get(conn, ~p"/api/ping")

    assert json_response(conn, expected_status) == expected_body
  end

  test "refuses a request with the 401 the API spec describes", %{conn: conn} do
    operation_id = "ping"

    conn = get(conn, ~p"/api/ping")

    assert_operation_response(conn, operation_id)
  end

  # The bot's token as config/test.exs sets it.
  @bot_token Application.compile_env!(:janus_server, [:api_tokens, :bot])

  for {label, header} <- [
        {"an unknown token", "Bearer unknown-api-token-0123456789abcdef"},
        {"another scheme", "Basic #{@bot_token}"},
        {"no token", "Bearer"},
        {"an empty token", "Bearer "},
        {"extra parts", "Bearer #{@bot_token} extra"}
      ] do
    test "refuses an API request whose Authorization header has #{label}", %{conn: conn} do
      header = unquote(header)
      expected_status = 401

      conn = conn |> put_req_header("authorization", header) |> get(~p"/api/ping")

      assert conn.status == expected_status
    end
  end

  # RFC 7235: the authentication scheme is case-insensitive.
  for scheme <- ["bearer", "BEARER"] do
    test "accepts the bot's token under the scheme written #{scheme}", %{conn: conn} do
      header = "#{unquote(scheme)} #{@bot_token}"
      expected_status = 200

      conn = conn |> put_req_header("authorization", header) |> get(~p"/api/ping")

      assert conn.status == expected_status
    end
  end

  test "accepts the web app's token", %{conn: conn} do
    expected_status = 200

    conn = conn |> put_api_token(:web) |> get(~p"/api/ping")

    assert conn.status == expected_status
  end

  # RFC 6750: a 401 names the scheme the client must use.
  test "names the bearer scheme when it refuses a request", %{conn: conn} do
    expected_challenge = ["Bearer"]

    conn = get(conn, ~p"/api/ping")

    assert get_resp_header(conn, "www-authenticate") == expected_challenge
  end

  for client <- [:bot, :web] do
    test "tells later code that the #{client} called", %{conn: conn} do
      client = unquote(client)

      conn = conn |> put_api_token(client) |> get(~p"/api/ping")

      assert conn.assigns.api_client == client
    end
  end

  for {label, headers, expected_reason} <- [
        {"no header", [], "no Authorization header"},
        {"a malformed header", [{"authorization", "Basic #{@bot_token}"}],
         "a malformed Authorization header"},
        {"an unknown token", [{"authorization", "Bearer unknown-api-token-0123456789abcdef"}],
         "an unknown token"}
      ] do
    test "logs a refusal for #{label} once, with its reason", %{conn: conn} do
      headers = unquote(headers)
      expected_line = "[warning] Refused an API request with #{unquote(expected_reason)}."
      conn = %{conn | req_headers: headers ++ conn.req_headers}

      log = capture_log(fn -> get(conn, ~p"/api/ping") end)

      assert {String.contains?(log, expected_line), length(String.split(log, "Refused")) - 1} ==
               {true, 1}
    end
  end
end
