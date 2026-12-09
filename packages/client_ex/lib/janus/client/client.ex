defmodule Janus.Client.Client do
  @moduledoc """
  The HTTP transport every generated operation of `Janus.Client` calls, as
  oapi_generator's default client (see its client author guide).

  The caller owns the configuration and passes it in the operation's `opts`:

    * `:base_url` (required): the server's base URL, such as
      `"http://localhost:4000"`. Without it the operation returns an error
      and sends nothing.
    * `:timeout`: how long the whole request may take, in milliseconds,
      connecting included. Defaults to 3000.
    * `:api_token`: the client's API token, sent as
      `Authorization: Bearer <token>`. Without it the request carries no
      Authorization header. The token never appears in a returned error.
    * `:request_id`: an ID to send as `X-Request-ID`, under which the server
      logs the request (it keeps one of 20 to 200 characters and makes its
      own otherwise), so the caller can match the server's lines with its
      own. Without it the request carries no such header.

  It returns `{:ok, response}` for a status from 200 to 299, the response
  decoded into the type the operation declares for the status, or else for
  the range response of its class, such as `2XX`, or else for its `default`
  response (see `Janus.Client.Decoder`); an empty body is decoded as null.
  Anything else is `{:error, %Janus.Client.Error{}}`,
  including a status outside 200 to 299 that the operation declares. A raise
  or exit while sending the request is an error too, never a crash of the
  caller. It never retries: a caller that wants to try again decides when.

  It sends what the current operations need: a method, a URL with the
  operation's query parameters, the Authorization and X-Request-ID headers
  and, for an operation with a request body, that body as JSON (see
  `Janus.Client.Encoder`).
  """

  alias Janus.Client.Decoder
  alias Janus.Client.Encoder
  alias Janus.Client.Error
  alias Janus.Client.Redaction

  @default_timeout_ms 3_000

  @doc false
  @spec request(map()) :: {:ok, term()} | {:error, Error.t()}
  def request(%{opts: opts} = operation) do
    timeout_ms = Keyword.get(opts, :timeout, @default_timeout_ms)

    api_token = Keyword.get(opts, :api_token)
    header_options = auth_options(api_token) ++ request_id_options(opts[:request_id])

    case Keyword.fetch(opts, :base_url) do
      {:ok, base_url} when is_binary(base_url) ->
        operation
        |> send_request(base_url, timeout_ms, header_options)
        |> without_api_token(api_token)

      _missing ->
        {:error, %Error{reason: :missing_base_url}}
    end
  end

  # Req sends `Authorization: Bearer <token>`, and redacts the token when it
  # inspects the request.
  defp auth_options(nil), do: []
  defp auth_options(api_token), do: [auth: {:bearer, api_token}]

  defp request_id_options(nil), do: []
  defp request_id_options(request_id), do: [headers: [{"x-request-id", request_id}]]

  # An error's details go to the caller's logs, and Req, Mint or a crash
  # report may hold the token there: Mint returns a header value it refuses,
  # and a formatted exception may inspect the request. Every copy of the
  # token in them is replaced, escaped ones and map keys included.
  defp without_api_token({:error, %Error{details: details} = error}, api_token)
       when is_binary(api_token) and api_token != "" do
    {:error, %{error | details: Redaction.redact(details, api_token)}}
  end

  defp without_api_token(result, _api_token), do: result

  # An operation with a request body sends it as JSON, encoded with the
  # type the operation declares for it. It runs inside run_bounded/2, since
  # encoding can raise (a string that is not valid UTF-8, a body of another
  # schema than the declared one).
  defp body_options(%{body: body, request: request_types}) do
    {content_type, type} = List.keyfind(request_types, "application/json", 0)

    [
      body: body |> Encoder.encode(type) |> JSON.encode!(),
      headers: [{"content-type", content_type}]
    ]
  end

  defp body_options(_operation), do: []

  # Req takes the request's headers once, so the X-Request-ID header and a
  # body's content type go together.
  defp merge_headers(options) do
    {headers, others} = Keyword.pop_values(options, :headers)

    case List.flatten(headers) do
      [] -> others
      merged -> [{:headers, merged} | others]
    end
  end

  # The generated operation takes its query parameters from its options and
  # passes the ones given, such as getEvent's acting_person_id; Req writes
  # them into the URL, percent-encoded. A nil option counts as not given, as
  # an optional body field left nil is not sent: Req would send it empty.
  defp query_options(%{query: query}) when is_list(query) do
    case Enum.reject(query, fn {_name, value} -> is_nil(value) end) do
      [] -> []
      given -> [params: given]
    end
  end

  defp query_options(_operation), do: []

  defp send_request(
         %{method: method, url: url, response: responses} = operation,
         base_url,
         timeout_ms,
         header_options
       ) do
    request_options =
      [
        method: method,
        base_url: base_url,
        url: url,
        # Decoded by decode_body/2 below, whatever the content type, so a body
        # that is not JSON is reported as such.
        decode_body: false,
        retry: false,
        connect_options: [timeout: timeout_ms],
        receive_timeout: timeout_ms
      ] ++ query_options(operation)

    send = fn ->
      Req.request(request_options ++ merge_headers(header_options ++ body_options(operation)))
    end

    case run_bounded(send, timeout_ms) do
      {:ok, {:ok, response}} ->
        decode_response(response, responses)

      {:ok, {:error, %Req.TransportError{reason: :timeout} = exception}} ->
        {:error, %Error{reason: :timeout, details: exception}}

      {:ok, {:error, exception}} ->
        {:error, %Error{reason: :unreachable, details: exception}}

      {:crashed, details} ->
        {:error, %Error{reason: :request_crashed, details: details}}

      :timeout ->
        {:error, %Error{reason: :timeout, details: {:no_answer_within_ms, timeout_ms}}}
    end
  end

  # Runs `request` in a process of its own, for at most `timeout_ms`.
  #
  # Req's timeouts bound each connect and each receive, not the whole
  # exchange: a server that keeps sending a little at a time never trips
  # them, so the process is killed once the time is up.
  #
  # The process is monitored, not linked, so that a raise or an exit while
  # encoding the body or inside Req or Finch (a base URL Req cannot parse, a
  # port out of range) comes back as `{:crashed, details}` instead of taking
  # the caller down. A
  # Task.Supervisor would do the same through `async_nolink`, but it would
  # give this library an application callback and a supervisor that every
  # caller starts, for a short-lived process that is never restarted.
  defp run_bounded(request, timeout_ms) do
    caller = self()
    result_ref = make_ref()

    {pid, monitor_ref} =
      spawn_monitor(fn ->
        result =
          try do
            {:ok, request.()}
          catch
            kind, reason -> {:crashed, Exception.format(kind, reason, __STACKTRACE__)}
          end

        send(caller, {result_ref, result})
      end)

    receive do
      {^result_ref, result} ->
        Process.demonitor(monitor_ref, [:flush])
        result

      {:DOWN, ^monitor_ref, :process, ^pid, reason} ->
        {:crashed, Exception.format_exit(reason)}
    after
      timeout_ms ->
        Process.exit(pid, :kill)
        await_down_and_drop_result(monitor_ref, result_ref)
        :timeout
    end
  end

  # The process may have sent its result just before it was killed. It sent
  # it before its DOWN, so once the DOWN is in, the result is in the mailbox
  # too if there was one, and is dropped.
  defp await_down_and_drop_result(monitor_ref, result_ref) do
    receive do
      {:DOWN, ^monitor_ref, :process, _pid, _reason} -> :ok
    end

    receive do
      {^result_ref, _result} -> :ok
    after
      0 -> :ok
    end
  end

  # The response the operation lists for the status, or else the range
  # response of its class (oapi_generator keeps a key such as `2XX` as the
  # string "2XX"), or else its `default` one, which covers every status it
  # does not list. Only a 2xx status is a success, whichever entry it matched.
  defp decode_response(%{status: status} = response, responses) do
    range_key = "#{div(status, 100)}XX"

    matched =
      List.keyfind(responses, status, 0) || List.keyfind(responses, range_key, 0) ||
        List.keyfind(responses, :default, 0)

    case matched do
      {_key, type} when status in 200..299 ->
        decode_body(response.body, type)

      {_key, type} ->
        details = decoded_or_raw(response.body, type)
        {:error, %Error{reason: {:error_response, status}, details: details}}

      nil ->
        reason = {:unexpected_status, response.status}
        {:error, %Error{reason: reason, details: response.body}}
    end
  end

  # The body of an error response, for the logs: decoded when it matches the
  # type the operation declares for the status, as it is otherwise.
  defp decoded_or_raw(raw_body, type) do
    case decode_body(raw_body, type) do
      {:ok, body} -> body
      {:error, _error} -> raw_body
    end
  end

  # No body, as with a 204, is null: the generator declares a response
  # without content as :null.
  defp decode_body("", type), do: Decoder.decode(nil, type)

  defp decode_body(raw_body, type) do
    case JSON.decode(raw_body) do
      {:ok, body} ->
        Decoder.decode(body, type)

      {:error, json_error} ->
        {:error, %Error{reason: :invalid_body, details: {json_error, raw_body}}}
    end
  end
end
