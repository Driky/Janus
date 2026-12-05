defmodule Janus.Client.Operations do
  @moduledoc """
  Provides API endpoint related to operations
  """

  @default_client Janus.Client.Client

  @doc """
  Check that the server answers
  """
  @spec ping(opts :: keyword) ::
          {:ok, Janus.Client.PingResponse.t()} | {:error, Janus.Client.Error.t()}
  def ping(opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [],
      call: {Janus.Client.Operations, :ping},
      url: "/api/ping",
      method: :get,
      response: [{200, {Janus.Client.PingResponse, :t}}, {401, {Janus.Client.ErrorResponse, :t}}],
      opts: opts
    })
  end
end
