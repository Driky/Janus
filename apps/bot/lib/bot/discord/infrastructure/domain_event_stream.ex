defmodule Bot.Discord.Infrastructure.DomainEventStream do
  @moduledoc """
  Reads the server's event stream, `GET /api/domain-events`.
  """

  use GenServer

  @stream_path "/api/domain-events"

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(options), do: GenServer.start_link(__MODULE__, options)

  @impl GenServer
  def init(options) do
    Process.flag(:trap_exit, true)

    state = %{
      base_url: Keyword.fetch!(options, :base_url),
      api_token: Keyword.fetch!(options, :api_token),
      connection: nil
    }

    {:ok, state, {:continue, :connect}}
  end

  @impl GenServer
  def handle_continue(:connect, state) do
    request = request(state)
    connection = spawn_link(fn -> read(request) end)
    {:noreply, %{state | connection: connection}}
  end

  @impl GenServer
  def handle_info({:EXIT, _connection, _reason}, state), do: {:noreply, state}

  defp request(state) do
    Req.new(
      base_url: state.base_url,
      url: @stream_path,
      auth: {:bearer, state.api_token},
      headers: [{"accept", "text/event-stream"}],
      into: :self,
      retry: false,
      receive_timeout: :infinity
    )
  end

  defp read(request) do
    _response = Req.get!(request)
    :ok
  end
end
