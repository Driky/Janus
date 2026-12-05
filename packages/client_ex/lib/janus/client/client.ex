defmodule Janus.Client.Client do
  @moduledoc """
  The HTTP transport every generated operation of `Janus.Client` calls.
  """

  @doc false
  def request(%{method: method, url: url, response: responses, opts: opts}) do
    {:ok, response} =
      Req.request(
        method: method,
        base_url: opts[:base_url],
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
