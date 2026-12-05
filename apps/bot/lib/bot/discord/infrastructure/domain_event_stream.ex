defmodule Bot.Discord.Infrastructure.DomainEventStream do
  @moduledoc """
  Reads the server's event stream, `GET /api/domain-events`.
  """

  use GenServer

  alias Bot.Discord.Infrastructure.DomainEventDispatcher
  alias Bot.Discord.Infrastructure.RecentEventIds
  alias Bot.Discord.Infrastructure.ServerSentEvents
  alias Janus.Client.DomainEvents
  alias Janus.Client.Error

  require Logger

  @stream_path "/api/domain-events"

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(options), do: GenServer.start_link(__MODULE__, options)

  @impl GenServer
  def init(options) do
    Process.flag(:trap_exit, true)

    state = %{
      base_url: Keyword.fetch!(options, :base_url),
      api_token: Keyword.fetch!(options, :api_token),
      dispatch_options: [
        handlers: Keyword.fetch!(options, :handlers),
        task_supervisor: Keyword.fetch!(options, :task_supervisor),
        timeout: Keyword.fetch!(options, :handler_timeout)
      ],
      retry: Keyword.fetch!(options, :retry),
      connection: nil,
      parser: ServerSentEvents.new(),
      position: nil,
      handled: RecentEventIds.new(Keyword.fetch!(options, :recent_event_ids))
    }

    {:ok, state, {:continue, :connect}}
  end

  @impl GenServer
  def handle_continue(:connect, state) do
    request = request(state)
    owner = self()
    connection = spawn_link(fn -> read(request, owner) end)
    {:noreply, %{state | connection: connection, parser: ServerSentEvents.new()}}
  end

  @impl GenServer
  def handle_info({:data, connection, chunk}, %{connection: connection} = state) do
    {items, parser} = ServerSentEvents.parse(state.parser, chunk)
    state = Enum.reduce(items, %{state | parser: parser}, &handle_item/2)
    {:noreply, state}
  end

  def handle_info({:EXIT, connection, _reason}, %{connection: connection} = state) do
    _timer = Process.send_after(self(), :reconnect, state.retry)
    {:noreply, %{state | connection: nil}}
  end

  def handle_info(:reconnect, state), do: {:noreply, state, {:continue, :connect}}

  defp handle_item({:message, sequence, data}, state) when is_binary(data) do
    {:ok, envelope} = JSON.decode(data)

    state =
      case DomainEvents.decode(envelope) do
        {:ok, event} ->
          handle_event(event, sequence, state)

        {:error, %Error{reason: :unknown_event_type, details: %{type: type}}} ->
          Logger.info(
            "Skipped the domain event #{envelope["id"]} (sequence #{sequence}) of type " <>
              "#{type}, which this bot does not know yet."
          )

          state
      end

    %{state | position: sequence}
  end

  # No data: the server moves the position past rows it skipped.
  defp handle_item({:message, sequence, nil = _data}, state) when is_binary(sequence),
    do: %{state | position: sequence}

  defp handle_item(_item, state), do: state

  defp handle_event(event, sequence, state) do
    if RecentEventIds.member?(state.handled, event.id) do
      state
    else
      :ok = DomainEventDispatcher.dispatch(event, sequence, state.dispatch_options)
      %{state | handled: RecentEventIds.put(state.handled, event.id)}
    end
  end

  defp request(state) do
    Req.new(
      base_url: state.base_url,
      url: @stream_path,
      auth: {:bearer, state.api_token},
      headers: [{"accept", "text/event-stream"} | last_event_id(state.position)],
      into: :self,
      retry: false,
      receive_timeout: :infinity
    )
  end

  defp last_event_id(nil = _position), do: []
  defp last_event_id(position), do: [{"last-event-id", position}]

  # The connection process: it sends the request, then hands every chunk of
  # the body to the stream process.
  defp read(request, owner) do
    response = Req.get!(request)
    forward(response, owner)
  end

  defp forward(response, owner) do
    message = receive do: (message -> message)

    case Req.parse_message(response, message) do
      {:ok, parts} ->
        Enum.each(parts, &forward_part(&1, owner))
        if :done in parts, do: :ok, else: forward(response, owner)

      _other ->
        :ok
    end
  end

  defp forward_part({:data, chunk}, owner), do: send(owner, {:data, self(), chunk})
  defp forward_part(_part, _owner), do: :ok
end
