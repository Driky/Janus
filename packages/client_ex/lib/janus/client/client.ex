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

  It returns `{:ok, response}`, the response decoded into the type the
  operation declares for the status (see `Janus.Client.Decoder`), or
  `{:error, %Janus.Client.Error{}}`. It never retries: a caller that wants to
  try again decides when.

  It sends what the current operations need: a method and a URL, with no
  request body or query parameters, since no operation in the spec has any
  yet.
  """

  alias Janus.Client.Decoder
  alias Janus.Client.Error

  @default_timeout_ms 3_000

  @doc false
  @spec request(map()) :: {:ok, term()} | {:error, Error.t()}
  def request(%{method: method, url: url, response: responses, opts: opts}) do
    timeout_ms = Keyword.get(opts, :timeout, @default_timeout_ms)

    case Keyword.fetch(opts, :base_url) do
      {:ok, base_url} when is_binary(base_url) ->
        send_request(method, base_url, url, responses, timeout_ms)

      _missing ->
        {:error, %Error{reason: :missing_base_url}}
    end
  end

  defp send_request(method, base_url, url, responses, timeout_ms) do
    # Request headers, such as an Authorization header built from a token in
    # `opts`, go in a `headers:` option here.
    request_options = [
      method: method,
      base_url: base_url,
      url: url,
      # Decoded by decode_body/2 below, whatever the content type, so a body
      # that is not JSON is reported as such.
      decode_body: false,
      retry: false,
      connect_options: [timeout: timeout_ms],
      receive_timeout: timeout_ms
    ]

    # Req's timeouts bound each connect and each receive, not the whole
    # exchange: a server that keeps sending a little at a time never trips
    # them. The task bounds the whole request, connect included.
    task = Task.async(fn -> Req.request(request_options) end)

    case Task.yield(task, timeout_ms) || Task.shutdown(task, :brutal_kill) do
      {:ok, {:ok, response}} ->
        decode_response(response, responses)

      {:ok, {:error, %Req.TransportError{reason: :timeout} = exception}} ->
        {:error, %Error{reason: :timeout, details: exception}}

      {:ok, {:error, exception}} ->
        {:error, %Error{reason: :unreachable, details: exception}}

      nil ->
        {:error, %Error{reason: :timeout, details: {:no_answer_within_ms, timeout_ms}}}
    end
  end

  # The response the operation lists for the status, or else its `default`
  # one, which covers every status it does not list. Only a 2xx status is a
  # success, whichever entry it matched.
  defp decode_response(%{status: status} = response, responses) do
    case List.keyfind(responses, status, 0) || List.keyfind(responses, :default, 0) do
      {_status_or_default, type} when status in 200..299 ->
        decode_body(response.body, type)

      {_status_or_default, type} ->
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
