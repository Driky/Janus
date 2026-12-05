defmodule Bot.Discord.Infrastructure.ServerClient do
  @moduledoc """
  The server port (`Bot.Discord.Application.Server`) over HTTP, through the
  generated client in `packages/client_ex`, at the base URL in the `:bot`
  application's `:server_base_url` (from `SERVER_BASE_URL`, see
  `config/runtime.exs`).
  """

  @behaviour Bot.Discord.Application.Server

  alias Janus.Client.Operations
  alias Janus.Client.PingResponse

  @impl true
  def ping do
    {:ok, %PingResponse{message: message}} =
      Operations.ping(base_url: Application.get_env(:bot, :server_base_url))

    {:ok, message}
  end
end
