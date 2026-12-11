defmodule Janus.Client.ClientTest do
  # Each test runs its own Bypass server on a free port, so they run in
  # parallel.
  use ExUnit.Case, async: true

  alias Janus.Client.Client
  alias Janus.Client.Error
  alias Janus.Client.ErrorResponse
  alias Janus.Client.ErrorResponseErrors
  alias Janus.Client.Operations
  alias Janus.Client.PingResponse
  alias Janus.Client.ResolveDiscordPersonRequest

  # The tests that call the transport directly, with responses no operation
  # in the spec lists yet, send it a request to this path.
  @path "/api/ping"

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

  test "sends the operation's request body as JSON, said to be JSON", %{
    bypass: bypass,
    base_url: base_url
  } do
    request = %ResolveDiscordPersonRequest{
      discord_user_id: "80351110224678912",
      display_name: "Ada"
    }

    expected_content_type = ["application/json"]
    expected_body = %{"discord_user_id" => "80351110224678912", "display_name" => "Ada"}
    person_body = ~s({"person_id":"01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f","created":true})
    test_process = self()

    Bypass.expect_once(bypass, "POST", "/api/persons/discord", fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      content_type = Plug.Conn.get_req_header(conn, "content-type")
      send(test_process, {:request, content_type, JSON.decode!(body)})
      Plug.Conn.resp(conn, 201, person_body)
    end)

    Operations.resolve_discord_person(request, base_url: base_url)

    assert_received {:request, ^expected_content_type, ^expected_body}
  end

  # No operation in the spec sends a nested body yet; TestEvent stands in
  # for one that would.
  test "sends a request body that nests schemas as nested JSON objects", %{
    bypass: bypass,
    base_url: base_url
  } do
    event = %Janus.Client.TestEvent{
      title: "Picnic",
      guests: [%Janus.Client.TestGuest{name: "Ada"}]
    }

    expected_body = %{"title" => "Picnic", "guests" => [%{"name" => "Ada"}]}
    test_process = self()

    request =
      base_url
      |> request_to([{201, :map}])
      |> Map.merge(%{
        method: :post,
        body: event,
        request: [{"application/json", {Janus.Client.TestEvent, :t}}]
      })

    Bypass.expect_once(bypass, "POST", @path, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test_process, {:body, JSON.decode!(body)})
      Plug.Conn.resp(conn, 201, "{}")
    end)

    Client.request(request)

    assert_received {:body, ^expected_body}
  end

  # JSON cannot hold a string that is not valid UTF-8, so encoding the body
  # raises, as it does for a body struct of another schema than the declared
  # one. That raise must come back as an error, not take the caller down.
  test "reports a request whose body cannot be encoded as JSON as crashed", %{
    base_url: base_url
  } do
    guest = %Janus.Client.TestGuest{name: <<0xFF>>}
    expected_reason = :request_crashed

    request =
      base_url
      |> request_to([{201, :map}])
      |> Map.merge(%{
        method: :post,
        body: guest,
        request: [{"application/json", {Janus.Client.TestGuest, :t}}]
      })

    assert {:error, %Error{reason: ^expected_reason}} = Client.request(request)
  end

  test "sends the API token as a bearer token", %{bypass: bypass, base_url: base_url} do
    api_token = "client-test-api-token-0123456789abcdef"
    expected_authorization = ["Bearer " <> api_token]
    ping_body = ~s({"message":"pong"})
    test_process = self()

    Bypass.expect_once(bypass, "GET", "/api/ping", fn conn ->
      send(test_process, {:authorization, Plug.Conn.get_req_header(conn, "authorization")})
      Plug.Conn.resp(conn, 200, ping_body)
    end)

    Operations.ping(base_url: base_url, api_token: api_token)

    assert_received {:authorization, ^expected_authorization}
  end

  # The event operations as the clients build on them: each reaches its
  # route with its body, the draft's schedule as a nested object.
  for {operation, args, method, path, expected_body} <- [
        {:draft_event,
         [
           %Janus.Client.DraftEventRequest{
             acting_person_id: "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b",
             server: %Janus.Client.DiscordServerContext{
               discord_server_id: "1100000000000000001",
               administrator: false
             },
             title: "Picnic by the lake",
             description: "",
             mode: "fixed_date",
             schedule: %Janus.Client.DraftEventSchedule{
               starts_at_local: "2027-06-12T18:00",
               time_zone: "Europe/Paris",
               duration_minutes: 180
             },
             idempotency_key: "discord-interaction:1300000000000000020"
           }
         ], "POST", "/api/events",
         %{
           "acting_person_id" => "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b",
           "server" => %{"discord_server_id" => "1100000000000000001", "administrator" => false},
           "title" => "Picnic by the lake",
           "description" => "",
           "mode" => "fixed_date",
           "schedule" => %{
             "starts_at_local" => "2027-06-12T18:00",
             "time_zone" => "Europe/Paris",
             "duration_minutes" => 180
           },
           "idempotency_key" => "discord-interaction:1300000000000000020"
         }},
        {:publish_event,
         [
           "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c",
           %Janus.Client.PublishEventRequest{
             acting_person_id: "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
           }
         ], "POST", "/api/events/0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c/publish",
         %{"acting_person_id" => "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"}}
      ] do
    test "#{operation} sends its body to #{method} #{path}", %{bypass: bypass, base_url: base_url} do
      args = unquote(Macro.escape(args))
      expected_body = unquote(Macro.escape(expected_body))
      not_implemented_body = ~s({"errors":{"detail":"Not Implemented"}})
      test_process = self()

      Bypass.expect_once(bypass, unquote(method), unquote(path), fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test_process, {:body, JSON.decode!(body)})
        Plug.Conn.resp(conn, 501, not_implemented_body)
      end)

      apply(Operations, unquote(operation), args ++ [[base_url: base_url]])

      assert_received {:body, ^expected_body}
    end
  end

  # getEvent names the acting Person in an optional query parameter, which
  # the generated operation takes from its options.
  test "sends an operation's query parameters in the URL", %{bypass: bypass, base_url: base_url} do
    event_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
    acting_person_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
    expected_query = %{"acting_person_id" => acting_person_id}
    not_found_body = ~s({"errors":{"detail":"Not Found"}})
    test_process = self()

    Bypass.expect_once(bypass, "GET", "/api/events/#{event_id}", fn conn ->
      conn = Plug.Conn.fetch_query_params(conn)
      send(test_process, {:query, conn.query_params})
      Plug.Conn.resp(conn, 404, not_found_body)
    end)

    Operations.get_event(event_id, base_url: base_url, acting_person_id: acting_person_id)

    assert_received {:query, ^expected_query}
  end

  # A caller that has no Person passes nil, as for an optional body field
  # left nil: it is not sent, rather than sent empty, which the server would
  # refuse as a malformed acting Person ID.
  test "sends no query parameter whose option is nil", %{bypass: bypass, base_url: base_url} do
    event_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
    expected_query_string = ""
    not_found_body = ~s({"errors":{"detail":"Not Found"}})
    test_process = self()

    Bypass.expect_once(bypass, "GET", "/api/events/#{event_id}", fn conn ->
      send(test_process, {:query_string, conn.query_string})
      Plug.Conn.resp(conn, 404, not_found_body)
    end)

    Operations.get_event(event_id, base_url: base_url, acting_person_id: nil)

    assert_received {:query_string, ^expected_query_string}
  end

  # The server logs each request under the ID it is sent, so a caller can
  # match the server's lines of a request with its own.
  test "sends the request ID it is given as X-Request-ID", %{bypass: bypass, base_url: base_url} do
    request_id = "discord-interaction-1300000000000000004"
    expected_header = [request_id]
    ping_body = ~s({"message":"pong"})
    test_process = self()

    Bypass.expect_once(bypass, "GET", "/api/ping", fn conn ->
      send(test_process, {:request_id, Plug.Conn.get_req_header(conn, "x-request-id")})
      Plug.Conn.resp(conn, 200, ping_body)
    end)

    Operations.ping(base_url: base_url, request_id: request_id)

    assert_received {:request_id, ^expected_header}
  end

  test "sends no request ID when it is given none", %{bypass: bypass, base_url: base_url} do
    ping_body = ~s({"message":"pong"})
    test_process = self()

    Bypass.expect_once(bypass, "GET", "/api/ping", fn conn ->
      send(test_process, {:request_id, Plug.Conn.get_req_header(conn, "x-request-id")})
      Plug.Conn.resp(conn, 200, ping_body)
    end)

    Operations.ping(base_url: base_url)

    assert_received {:request_id, []}
  end

  # A request with a body has its content type to send too.
  test "sends the request ID beside a request body's content type", %{
    bypass: bypass,
    base_url: base_url
  } do
    request_id = "discord-interaction-1300000000000000004"

    request = %ResolveDiscordPersonRequest{
      discord_user_id: "80351110224678912",
      display_name: "Ada"
    }

    expected_headers = {["application/json"], [request_id]}
    person_body = ~s({"person_id":"01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f","created":true})
    test_process = self()

    Bypass.expect_once(bypass, "POST", "/api/persons/discord", fn conn ->
      headers =
        {Plug.Conn.get_req_header(conn, "content-type"),
         Plug.Conn.get_req_header(conn, "x-request-id")}

      send(test_process, {:headers, headers})
      Plug.Conn.resp(conn, 201, person_body)
    end)

    Operations.resolve_discord_person(request, base_url: base_url, request_id: request_id)

    assert_received {:headers, ^expected_headers}
  end

  test "sends no Authorization header without an API token", %{bypass: bypass, base_url: base_url} do
    expected_authorization = []
    ping_body = ~s({"message":"pong"})
    test_process = self()

    Bypass.expect_once(bypass, "GET", "/api/ping", fn conn ->
      send(test_process, {:authorization, Plug.Conn.get_req_header(conn, "authorization")})
      Plug.Conn.resp(conn, 200, ping_body)
    end)

    Operations.ping(base_url: base_url)

    assert_received {:authorization, ^expected_authorization}
  end

  # Mint refuses a header value with a newline and returns it in its error,
  # which the client would hand back in the error's details, and the caller
  # write to its log.
  test "keeps the API token out of the error when the header cannot be sent", %{
    base_url: base_url
  } do
    sentinel = "sentinel-api-token-0123456789abcdef"
    api_token = sentinel <> "\n"

    {:error, error} = Operations.ping(base_url: base_url, api_token: api_token)

    refute inspect(error, limit: :infinity, printable_limit: :infinity) =~ sentinel
  end

  # A guard, not the proof of the redaction: a crash report is formatted from
  # the exception and its stack, which may inspect the request that carries
  # the token, but Req's inspect already redacts the Authorization header
  # today, so this passes with or without the client's own redaction. It
  # guards against Req changing that. The test above, where Mint refuses the
  # header, is the one that proves the redaction.
  test "keeps the API token out of a crashed request's error should Req stop redacting it" do
    sentinel = "sentinel-api-token-0123456789abcdef"
    unparsable_base_url = "not a url"

    {:error, %Error{reason: :request_crashed} = error} =
      Operations.ping(base_url: unparsable_base_url, api_token: sentinel)

    refute inspect(error, limit: :infinity, printable_limit: :infinity) =~ sentinel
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

  # Req raises on a base URL it cannot parse, and Finch exits on a port out
  # of range. Either must come back as an error, not take the caller down.
  for {label, base_url} <- [
        {"Req raises", "not a url"},
        {"Finch exits", "http://localhost:99999"}
      ] do
    test "reports a request that crashes because #{label} as crashed" do
      base_url = unquote(base_url)
      expected_reason = :request_crashed

      assert {:error, %Error{reason: ^expected_reason}} = Operations.ping(base_url: base_url)
    end
  end

  test "gives up on a server that answers after the timeout", %{
    bypass: bypass,
    base_url: base_url
  } do
    timeout_ms = 100
    answer_delay_ms = 1_000
    ping_body = ~s({"message":"pong"})
    expected_reason = :timeout

    Bypass.stub(bypass, "GET", "/api/ping", fn conn ->
      # The sleep stands in for server latency, not process synchronisation.
      Process.sleep(answer_delay_ms)
      Plug.Conn.resp(conn, 200, ping_body)
    end)

    assert {:error, %Error{reason: ^expected_reason}} =
             Operations.ping(base_url: base_url, timeout: timeout_ms)

    # The client closed the connection while the handler was still waiting,
    # so Cowboy shut the handler down, which Bypass would otherwise report as
    # this test failing.
    Bypass.pass(bypass)
  end

  # Each piece arrives well within the timeout, so only a bound on the whole
  # exchange stops the client from waiting for the full answer.
  test "gives up on a server that keeps sending its answer past the timeout", %{
    bypass: bypass,
    base_url: base_url
  } do
    timeout_ms = 200
    piece_interval_ms = 50
    leading_space_count = 20
    ping_body = ~s({"message":"pong"})
    expected_reason = :timeout

    Bypass.stub(bypass, "GET", "/api/ping", fn conn ->
      conn = Plug.Conn.send_chunked(conn, 200)

      conn =
        Enum.reduce(1..leading_space_count, conn, fn _piece, conn ->
          # The sleep stands in for server latency, not process synchronisation.
          Process.sleep(piece_interval_ms)
          {:ok, conn} = Plug.Conn.chunk(conn, " ")
          conn
        end)

      {:ok, conn} = Plug.Conn.chunk(conn, ping_body)
      conn
    end)

    assert {:error, %Error{reason: ^expected_reason}} =
             Operations.ping(base_url: base_url, timeout: timeout_ms)

    # As above: the handler is shut down once the client closes the
    # connection.
    Bypass.pass(bypass)
  end

  for status <- [204, 404, 500, 503] do
    test "reports a #{status} answer, which the operation does not list, with its status", %{
      bypass: bypass,
      base_url: base_url
    } do
      status = unquote(status)
      expected_reason = {:unexpected_status, status}

      Bypass.expect_once(bypass, "GET", "/api/ping", fn conn ->
        Plug.Conn.resp(conn, status, "")
      end)

      assert {:error, %Error{reason: ^expected_reason}} = Operations.ping(base_url: base_url)
    end
  end

  test "reports the server refusing the API token as a 401 error response, with its typed body",
       %{bypass: bypass, base_url: base_url} do
    status = 401
    unauthorized_body = ~s({"errors":{"detail":"Unauthorized"}})
    expected_reason = {:error_response, status}
    expected_details = %ErrorResponse{errors: %ErrorResponseErrors{detail: "Unauthorized"}}

    Bypass.expect_once(bypass, "GET", "/api/ping", fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(status, unauthorized_body)
    end)

    assert {:error, %Error{reason: ^expected_reason, details: ^expected_details}} =
             Operations.ping(base_url: base_url)
  end

  # A spec may describe the body of an error status, such as Phoenix's
  # {"errors": ...}; the status is still a failure.
  test "reports a listed error status as an error response, with its decoded body", %{
    bypass: bypass,
    base_url: base_url
  } do
    status = 503
    error_body = ~s({"errors":{"detail":"Service Unavailable"}})
    request = request_to(base_url, [{200, {PingResponse, :t}}, {status, :map}])
    expected_reason = {:error_response, status}
    expected_details = %{"errors" => %{"detail" => "Service Unavailable"}}

    Bypass.expect_once(bypass, "GET", @path, fn conn ->
      Plug.Conn.resp(conn, status, error_body)
    end)

    assert {:error, %Error{reason: ^expected_reason, details: ^expected_details}} =
             Client.request(request)
  end

  # A proxy in front of the server may answer an error status with its own
  # page: the status is what matters, and the body is kept for the logs.
  test "reports a listed error status whose body does not match as an error response, with its raw body",
       %{bypass: bypass, base_url: base_url} do
    status = 503
    html_body = "<html>Service Unavailable</html>"
    request = request_to(base_url, [{200, {PingResponse, :t}}, {status, :map}])
    expected_reason = {:error_response, status}

    Bypass.expect_once(bypass, "GET", @path, fn conn ->
      Plug.Conn.resp(conn, status, html_body)
    end)

    assert {:error, %Error{reason: ^expected_reason, details: ^html_body}} =
             Client.request(request)
  end

  # A spec's `default` response covers every status it does not list, and
  # oapi_generator writes it as :default. The 2xx rule still applies.
  for {status, body, expected} <- [
        {201, ~s({"id":7}), {:ok, %{"id" => 7}}},
        {500, ~s({"errors":{"detail":"Internal Server Error"}}),
         {:error,
          %Error{
            reason: {:error_response, 500},
            details: %{"errors" => %{"detail" => "Internal Server Error"}}
          }}}
      ] do
    test "decodes a #{status} answer with the default response the operation lists", %{
      bypass: bypass,
      base_url: base_url
    } do
      status = unquote(status)
      body = unquote(body)
      request = request_to(base_url, [{200, {PingResponse, :t}}, {:default, :map}])
      expected = unquote(Macro.escape(expected))

      Bypass.expect_once(bypass, "GET", @path, fn conn ->
        Plug.Conn.resp(conn, status, body)
      end)

      assert Client.request(request) == expected
    end
  end

  # A spec's range response, such as `2XX`, covers every status of its class
  # that the operation does not list, and oapi_generator keeps it as the
  # string "2XX". It comes before `default`, whose PingResponse type neither
  # body below matches. The 2xx rule still applies.
  for {status, body, expected} <- [
        {201, ~s({"id":7}), {:ok, %{"id" => 7}}},
        {503, ~s({"errors":{"detail":"Service Unavailable"}}),
         {:error,
          %Error{
            reason: {:error_response, 503},
            details: %{"errors" => %{"detail" => "Service Unavailable"}}
          }}}
      ] do
    test "decodes a #{status} answer with the range response the operation lists", %{
      bypass: bypass,
      base_url: base_url
    } do
      status = unquote(status)
      body = unquote(body)

      responses = [
        {200, {PingResponse, :t}},
        {"2XX", :map},
        {"5XX", :map},
        {:default, {PingResponse, :t}}
      ]

      request = request_to(base_url, responses)
      expected = unquote(Macro.escape(expected))

      Bypass.expect_once(bypass, "GET", @path, fn conn ->
        Plug.Conn.resp(conn, status, body)
      end)

      assert Client.request(request) == expected
    end
  end

  # oapi_generator declares a response without content, such as a 204, as
  # :null.
  test "decodes an empty body as null against the type the operation declares", %{
    bypass: bypass,
    base_url: base_url
  } do
    status = 204
    request = request_to(base_url, [{status, :null}])

    Bypass.expect_once(bypass, "GET", @path, fn conn ->
      Plug.Conn.resp(conn, status, "")
    end)

    assert Client.request(request) == {:ok, nil}
  end

  test "reports a body that is not JSON as invalid", %{bypass: bypass, base_url: base_url} do
    html_body = "<html>pong</html>"
    expected_reason = :invalid_body

    Bypass.expect_once(bypass, "GET", "/api/ping", fn conn ->
      Plug.Conn.resp(conn, 200, html_body)
    end)

    assert {:error, %Error{reason: ^expected_reason}} = Operations.ping(base_url: base_url)
  end

  # The request map a generated operation passes to the transport, as
  # Janus.Client.Operations.ping/1 builds it, with the given responses.
  defp request_to(base_url, responses) do
    %{
      args: [],
      call: {Operations, :ping},
      url: @path,
      method: :get,
      response: responses,
      opts: [base_url: base_url]
    }
  end
end
