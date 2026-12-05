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

  # A crash report prints the state: the API token stays out of it.
  @derive {Inspect, except: [:api_token]}
  defstruct [
    :base_url,
    :api_token,
    :dispatch_options,
    :retry,
    :max_backoff,
    :stall_timeout,
    :watchdog,
    :connection,
    :parser,
    :position,
    :handled,
    failures: 0,
    connected?: false
  ]

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(options), do: GenServer.start_link(__MODULE__, options)

  @impl GenServer
  def init(options) do
    Process.flag(:trap_exit, true)

    state = %__MODULE__{
      base_url: Keyword.fetch!(options, :base_url),
      api_token: Keyword.fetch!(options, :api_token),
      dispatch_options: [
        handlers: Keyword.fetch!(options, :handlers),
        task_supervisor: Keyword.fetch!(options, :task_supervisor),
        timeout: Keyword.fetch!(options, :handler_timeout)
      ],
      retry: Keyword.fetch!(options, :retry),
      max_backoff: Keyword.fetch!(options, :max_backoff),
      stall_timeout: Keyword.fetch!(options, :stall_timeout),
      watchdog: nil,
      failures: 0,
      connected?: false,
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

    state = %{state | connection: connection, connected?: false, parser: ServerSentEvents.new()}
    {:noreply, rearm_watchdog(state)}
  end

  @impl GenServer
  def handle_info({:data, connection, chunk}, %{connection: connection} = state) do
    state = rearm_watchdog(state)
    {items, parser} = ServerSentEvents.parse(state.parser, chunk)
    state = Enum.reduce(items, %{state | parser: parser}, &handle_item/2)
    {:noreply, state}
  end

  def handle_info({:connected, connection}, %{connection: connection} = state) do
    Logger.info(
      "Connected to the domain event stream at #{state.base_url}, #{resume_point(state.position)}."
    )

    {:noreply, rearm_watchdog(%{state | connected?: true, failures: 0})}
  end

  def handle_info({:stalled, token}, %{watchdog: {token, _timer}} = state) do
    Logger.warning(
      "The domain event stream at #{state.base_url} sent nothing for #{state.stall_timeout} ms, " <>
        "so the bot dropped the connection."
    )

    Process.exit(state.connection, :kill)
    {:noreply, %{state | watchdog: nil}}
  end

  # A watchdog rearmed or dropped since its timer fired.
  def handle_info({:stalled, _token}, state), do: {:noreply, state}

  def handle_info({:EXIT, connection, reason}, %{connection: connection} = state) do
    log_end(reason, state)
    failures = if state.connected?, do: 0, else: state.failures + 1
    delay = reconnect_delay(state.retry, failures, state.max_backoff)

    Logger.info("Reconnecting to the domain event stream at #{state.base_url} in #{delay} ms.")

    _timer = Process.send_after(self(), :reconnect, delay)
    {:noreply, %{disarm_watchdog(state) | connection: nil, failures: failures}}
  end

  def handle_info(:reconnect, state), do: {:noreply, state, {:continue, :connect}}

  defp handle_item({:message, sequence, data}, state) when is_binary(data) do
    state =
      with {:ok, envelope} <- JSON.decode(data),
           {:ok, event} <- DomainEvents.decode(envelope) do
        handle_event(event, sequence, state)
      else
        {:error, %Error{reason: :unknown_event_type, details: %{type: type}}} ->
          Logger.info(
            "Skipped the domain event #{envelope_id(data)} (sequence #{sequence}) of type " <>
              "#{type}, which this bot does not know yet."
          )

          state

        {:error, reason} ->
          Logger.warning(
            "Skipped the message at sequence #{sequence} of the domain event stream: its data " <>
              "is not a DomainEvent envelope: #{inspect(reason, limit: 50, printable_limit: 500)}"
          )

          state
      end

    %{state | position: sequence}
  end

  # Restarts the stall timer: each message from the connection shows it is
  # alive. The token tells a timer that fired before it was cancelled, its
  # message already queued, from the current one.
  defp rearm_watchdog(state) do
    state = disarm_watchdog(state)
    token = make_ref()
    timer = Process.send_after(self(), {:stalled, token}, state.stall_timeout)
    %{state | watchdog: {token, timer}}
  end

  defp disarm_watchdog(%{watchdog: nil} = state), do: state

  defp disarm_watchdog(%{watchdog: {_token, timer}} = state) do
    _remaining = Process.cancel_timer(timer)
    %{state | watchdog: nil}
  end

  # The server's retry time after a connection that worked, doubled for each
  # failed connect in a row after the first, up to the cap.
  defp reconnect_delay(retry, 0 = _failures, _max_backoff), do: retry

  defp reconnect_delay(retry, failures, max_backoff),
    do: min(retry * Integer.pow(2, failures - 1), max(max_backoff, retry))

  defp log_end({:shutdown, {:status, 401}}, state) do
    Logger.error(
      "The server rejected the bot's API token (401) on the domain event stream at " <>
        "#{state.base_url}; check SERVER_API_TOKEN."
    )
  end

  defp log_end({:shutdown, {:status, 406}}, state) do
    Logger.error(
      "The server at #{state.base_url} answered 406 to the domain event stream: it does not " <>
        "serve text/event-stream there; check that SERVER_BASE_URL is the Janus server."
    )
  end

  defp log_end({:shutdown, {:status, 400}}, state) do
    Logger.error(
      "The server at #{state.base_url} answered 400 to the domain event stream: it refused " <>
        "the Last-Event-ID the bot sent (#{state.position || "none"})."
    )
  end

  defp log_end({:shutdown, {:status, status}}, state) do
    Logger.warning(
      "The domain event stream at #{state.base_url} failed: the server answered with " <>
        "status #{status}."
    )
  end

  defp log_end({:shutdown, {:unreachable, exception}}, state) do
    Logger.warning(
      "The domain event stream at #{state.base_url} failed: the server is unreachable " <>
        "(#{Exception.message(exception)})."
    )
  end

  defp log_end({:shutdown, {:broke, exception}}, state) do
    Logger.warning(
      "The domain event stream at #{state.base_url} broke while streaming: " <>
        "#{Exception.message(exception)}"
    )
  end

  defp log_end({:shutdown, :ended}, state),
    do: Logger.info("The server ended the domain event stream at #{state.base_url}.")

  # The stall watchdog killed it, and logged why.
  defp log_end(:killed, _state), do: :ok

  # Req raises on some requests it cannot make, such as a port out of range,
  # in the process Finch makes the request in, which is linked to the
  # connection process and takes it down.
  defp log_end(reason, state) do
    Logger.error(
      "The domain event stream request to #{state.base_url} crashed: " <>
        Exception.format_exit(reason)
    )
  end

  defp handle_item({:retry, retry}, state), do: %{state | retry: retry}

  # No data: the server moves the position past rows it skipped.
  defp handle_item({:message, sequence, nil = _data}, state) when is_binary(sequence),
    do: %{state | position: sequence}

  defp handle_item(_item, state), do: state

  # The envelope's ID, for the log line of an event skipped for its type.
  defp envelope_id(data) do
    case JSON.decode!(data) do
      %{"id" => id} when is_binary(id) -> id
      envelope -> inspect(envelope["id"])
    end
  end

  defp handle_event(event, sequence, state) do
    if RecentEventIds.member?(state.handled, event.id) do
      Logger.debug(
        "Skipped the domain event #{event.id} (sequence #{sequence}), " <>
          "which this bot handled already."
      )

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

  defp resume_point(nil = _position), do: "reading from the start of the outbox"
  defp resume_point(position), do: "resuming after sequence #{position}"

  defp last_event_id(nil = _position), do: []
  defp last_event_id(position), do: [{"last-event-id", position}]

  # The connection process: it sends the request, then hands every chunk of
  # the body to the stream process.
  defp read(request, owner) do
    request
    |> Req.get()
    |> handle_response(owner)
  end

  defp handle_response(result, owner) do
    case result do
      {:ok, %Req.Response{status: 200} = response} ->
        send(owner, {:connected, self()})
        forward(response, owner)

      {:ok, %Req.Response{status: status} = response} ->
        :ok = Req.cancel_async_response(response)
        exit({:shutdown, {:status, status}})

      {:error, exception} ->
        exit({:shutdown, {:unreachable, exception}})
    end
  end

  defp forward(response, owner) do
    message = receive do: (message -> message)

    case Req.parse_message(response, message) do
      {:ok, parts} ->
        Enum.each(parts, &forward_part(&1, owner))
        if :done in parts, do: exit({:shutdown, :ended}), else: forward(response, owner)

      {:error, exception} ->
        exit({:shutdown, {:broke, exception}})

      :unknown ->
        forward(response, owner)
    end
  end

  defp forward_part({:data, chunk}, owner), do: send(owner, {:data, self(), chunk})
  defp forward_part(_part, _owner), do: :ok
end
