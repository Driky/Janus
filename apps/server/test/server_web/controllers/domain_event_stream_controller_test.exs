defmodule ServerWeb.DomainEventStreamControllerTest do
  use ServerWeb.ConnCase, async: true

  alias OpenApiSpex.{Parameter, Reference}

  test "refuses a request without an API token with 401, before it starts streaming", %{
    conn: conn
  } do
    expected_status = 401
    expected_body = %{"errors" => %{"detail" => "Unauthorized"}}

    conn = get(conn, ~p"/api/domain-events")

    assert json_response(conn, expected_status) == expected_body
  end

  # The stream answers in one format only, so a client that cannot read an
  # `text/event-stream` gets 406 before anything is streamed.
  test "answers a request that takes no text/event-stream with the 406 the API spec describes", %{
    conn: conn
  } do
    json_only = "application/json"
    expected_status = 406

    {_status, _headers, body} =
      assert_error_sent(expected_status, fn ->
        conn
        |> put_api_token(:bot)
        |> put_req_header("accept", json_only)
        |> get(~p"/api/domain-events")
      end)

    assert_error_body_described(body, :get, "/api/domain-events", expected_status)
  end

  # A client that sends a position the stream cannot read must hear about it:
  # starting over from the first domain event, or from the latest, would hide a
  # bug in the client.
  for {label, values} <- [
        {"letters", ["latest"]},
        {"a negative number", ["-1"]},
        {"a fraction", ["12.5"]},
        {"spaces around the digits", [" 12"]},
        {"a bare sequence past the largest sequence", ["9223372036854775808"]},
        {"a transaction ID past the largest transaction ID", ["18446744073709551616-1"]},
        {"a sequence past the largest sequence", ["1-9223372036854775808"]},
        {"a third part", ["1-2-3"]},
        {"a missing sequence", ["742-"]},
        {"the header twice", ["12", "13"]}
      ] do
    test "refuses a Last-Event-ID with #{label} with the 400 the API spec describes", %{
      conn: conn
    } do
      values = unquote(values)
      expected_status = 400

      expected_detail =
        "Last-Event-ID must be one position the stream sent, <transaction>-<sequence> " <>
          "(a transaction ID of at most 18446744073709551615 and a sequence of at most " <>
          "9223372036854775807, in decimal digits), or a bare sequence of at most " <>
          "9223372036854775807 that an earlier server sent"

      # put_req_header/3 would keep one value; a client can send several.
      conn = put_api_token(conn, :bot)
      conn = %{conn | req_headers: conn.req_headers ++ Enum.map(values, &{"last-event-id", &1})}

      conn = get(conn, ~p"/api/domain-events")

      assert %{"errors" => %{"detail" => ^expected_detail}} = json_response(conn, expected_status)

      assert_error_body_described(
        response(conn, expected_status),
        :get,
        "/api/domain-events",
        expected_status
      )
    end
  end

  # A restore into a new Postgres cluster restarts transaction IDs low, so
  # a bot that kept its position holds one this database has not reached:
  # served, it would hear nothing for possibly millions of transactions.
  # The bot answers a 400 by reading from the start of the outbox.
  test "refuses a Last-Event-ID from another database with the 400 the API spec describes", %{
    conn: conn
  } do
    foreign_last_event_id = "18446744073709551615-1"
    expected_status = 400

    expected_detail =
      "Last-Event-ID 18446744073709551615-1 is a position of another database: " <>
        "its transaction ID is one this database has not handed out yet " <>
        "(was the database restored?), so read from the start of the stream"

    conn =
      conn
      |> put_api_token(:bot)
      |> put_req_header("last-event-id", foreign_last_event_id)
      |> get(~p"/api/domain-events")

    assert %{"errors" => %{"detail" => ^expected_detail}} = json_response(conn, expected_status)

    assert_error_body_described(
      response(conn, expected_status),
      :get,
      "/api/domain-events",
      expected_status
    )
  end

  # OpenAPI 3.0 cannot describe a stream of messages, so the 200 names the
  # schema of each message's data, and the header that resumes the stream
  # is a documented parameter.
  test "the API spec describes the stream's messages as DomainEvent envelopes and its Last-Event-ID header" do
    path = "/api/domain-events"
    event_stream = "text/event-stream"
    expected_schema = %Reference{"$ref": "#/components/schemas/DomainEvent"}
    header_name = :"Last-Event-ID"

    operation = ServerWeb.ApiSpec.spec().paths[path].get
    ok = operation.responses[200]

    assert Map.keys(ok.content) == [event_stream]
    assert ok.content[event_stream].schema == expected_schema

    assert [%Parameter{name: ^header_name, in: :header, required: false}] =
             Enum.filter(operation.parameters, &(&1.in == :header))
  end
end
