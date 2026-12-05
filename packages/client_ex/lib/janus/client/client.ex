defmodule Janus.Client.Client do
  @moduledoc """
  The HTTP transport every generated operation of `Janus.Client` calls.
  """

  alias Janus.Client.Error

  @doc false
  def request(%{method: method, url: url, response: responses, opts: opts}) do
    case Keyword.fetch(opts, :base_url) do
      {:ok, base_url} when is_binary(base_url) ->
        send_request(method, base_url, url, responses)

      _missing ->
        {:error, %Error{reason: :missing_base_url}}
    end
  end

  defp send_request(method, base_url, url, responses) do
    {:ok, response} =
      Req.request(
        method: method,
        base_url: base_url,
        url: url,
        decode_body: false,
        retry: false
      )

    {_status, {module, type}} = List.keyfind(responses, response.status, 0)
    {:ok, body} = JSON.decode(response.body)

    fields =
      for {name, _field_type} <- module.__fields__(type) do
        {name, Map.get(body, Atom.to_string(name))}
      end

    {:ok, struct(module, fields)}
  end
end
