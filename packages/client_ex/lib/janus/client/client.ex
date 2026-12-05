defmodule Janus.Client.Client do
  @moduledoc """
  The HTTP transport every generated operation of `Janus.Client` calls.
  """

  alias Janus.Client.Error

  @default_timeout_ms 3_000

  @doc false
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
    request_options = [
      method: method,
      base_url: base_url,
      url: url,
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

  defp decode_response(response, responses) do
    case List.keyfind(responses, response.status, 0) do
      {_status, type} ->
        decode_body(response.body, type)

      nil ->
        reason = {:unexpected_status, response.status}
        {:error, %Error{reason: reason, details: response.body}}
    end
  end

  defp decode_body(raw_body, {module, type}) do
    case JSON.decode(raw_body) do
      {:ok, body} ->
        fields =
          for {name, _field_type} <- module.__fields__(type) do
            {name, Map.get(body, Atom.to_string(name))}
          end

        {:ok, struct(module, fields)}

      {:error, json_error} ->
        {:error, %Error{reason: :invalid_body, details: {json_error, raw_body}}}
    end
  end
end
