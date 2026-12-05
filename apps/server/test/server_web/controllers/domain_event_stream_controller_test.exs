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
