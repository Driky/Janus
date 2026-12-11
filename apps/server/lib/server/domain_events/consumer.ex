defmodule Server.DomainEvents.Consumer do
  @moduledoc """
  A durable consumer of the outbox that runs in the server: it hands every
  domain event past its checkpoint to its handler
  (`Server.DomainEvents.ConsumerHandler`), in reading order, and saves its
  checkpoint after each.

  A crash of the handler on a domain event is reported
  (`Server.DomainEvents.StreamCrashes`), and the consumer stops there, its
  checkpoint kept before it, to try it again. The third crash in a row
  there parks it, saving the checkpoint at it, and the consumer moves past
  it.
  """

  use GenServer

  require Logger

  alias Server.DomainEvents.{
    ClaimedReplay,
    ConsumerPositions,
    Feed,
    ParkedStreamMessages,
    Position,
    StoredEvent,
    StreamCrashes
  }

  @default_batch_size 100
  @default_poll_interval 5_000
  @default_held_back_retry 50
  @default_failure_backoff 1_000
  @default_max_failure_backoff 60_000

  # Emitted once per crash of a handler; ServerWeb.Telemetry counts it.
  @crash_event [:server, :domain_events, :consumer, :crash]

  @typedoc """
  How a catch-up ended: every domain event read, with what the last read
  said of the visibility horizon, or stopped at a crash of the handler, at
  its position, or at the database away, or at another failure outside
  the handler, which it logged.
  """
  @type outcome ::
          {:caught_up, Feed.horizon()} | {:crashed, Position.t()} | :database_away | :failed

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(options), do: GenServer.start_link(__MODULE__, options)

  @impl GenServer
  def init(options) do
    # Before the first read, so a domain event committed between that read
    # and the subscription still wakes the consumer.
    :ok = Feed.subscribe(Keyword.take(options, [:pubsub]))

    state = %{
      consumer: Keyword.fetch!(options, :consumer),
      handler: Keyword.fetch!(options, :handler),
      poll_interval: Keyword.get(options, :poll_interval, @default_poll_interval),
      failure_backoff: Keyword.get(options, :failure_backoff, @default_failure_backoff),
      max_failure_backoff:
        Keyword.get(options, :max_failure_backoff, @default_max_failure_backoff),
      held_back_retry: Keyword.get(options, :held_back_retry, @default_held_back_retry),
      catch_up_options: Keyword.take(options, [:batch_size, :feed]),
      backoff: nil,
      retry_after: nil,
      timer: nil
    }

    {:ok, state, {:continue, :read}}
  end

  @impl GenServer
  def handle_continue(:read, state), do: read(state)

  @impl GenServer
  def handle_info({Feed, :appended}, state) do
    :ok = drain_wake_ups()
    read(state)
  end

  def handle_info({:read, token}, %{timer: %{token: token}} = state), do: read(state)

  # A timer a read by a wake-up replaced, whose message was already sent.
  def handle_info({:read, _stale_timer}, state), do: {:noreply, state}

  defp read(state) do
    case catch_up(state.consumer, state.handler, state.catch_up_options) do
      {:caught_up, horizon} -> {:noreply, state |> Map.put(:backoff, nil) |> next_read(horizon)}
      _stopped -> {:noreply, back_off(%{state | retry_after: nil})}
    end
  end

  # Held back rows wait for an older transaction to end, and nothing wakes
  # the consumer when it does unless it recorded a domain event: most such
  # transactions are short, so the consumer reads again soon, after a delay
  # that doubles up to the poll interval while it stays held back.
  defp next_read(state, :clear),
    do: read_again_in(%{state | retry_after: nil}, state.poll_interval)

  defp next_read(state, {:held_back, _xmin}) do
    retry_after =
      if state.retry_after,
        do: min(state.retry_after * 2, state.poll_interval),
        else: min(state.held_back_retry, state.poll_interval)

    read_again_in(%{state | retry_after: retry_after}, retry_after)
  end

  # A catch-up that stopped (the database away, a crash of the handler)
  # tries again soon, then twice as late each time it stops again, up to
  # the longest backoff, so a database that stays down is not read in a
  # tight loop, and a crash reaches its third in a row, which parks it.
  defp back_off(state) do
    delay = state.backoff || state.failure_backoff
    backoff = min(delay * 2, state.max_failure_backoff)
    read_again_in(%{state | backoff: backoff}, min(delay, state.max_failure_backoff))
  end

  # One timer at a time: a read by a wake-up replaces the one pending.
  defp read_again_in(state, delay) do
    _cancelled = state.timer && Process.cancel_timer(state.timer.ref)
    token = make_ref()
    timer = %{token: token, ref: Process.send_after(self(), {:read, token}, delay)}
    %{state | timer: timer}
  end

  # One catch-up reads everything committed so far, so the wake-ups queued
  # behind the one being handled have nothing left to announce.
  defp drain_wake_ups do
    receive do
      {Feed, :appended} -> drain_wake_ups()
    after
      0 -> :ok
    end
  end

  @doc """
  Hands every domain event past the checkpoint of `consumer` to `handler`,
  once.
  """
  @spec catch_up(String.t(), module(), keyword()) :: outcome()
  def catch_up(consumer, handler, options \\ []) do
    batch_size = Keyword.get(options, :batch_size, @default_batch_size)
    feed = Keyword.get(options, :feed, Feed)

    try do
      position =
        case ConsumerPositions.fetch(consumer) do
          {:ok, position} -> position
          :none -> Position.start()
        end

      read_from(consumer, handler, feed, position, batch_size)
    catch
      kind, reason -> report_failure(consumer, kind, reason, __STACKTRACE__)
    end
  end

  # What failed outside the handler (a read of the outbox or of the
  # checkpoint, a save of it, a crash report) stops the catch-up rather
  # than crash the process, which would only restart it to fail the same
  # way: the database away is a warning, anything else (a missing table
  # or grant) an error, and the process tries again later.
  defp report_failure(consumer, kind, reason, stacktrace) do
    if database_away?(kind, reason) do
      Logger.warning(
        "consumer #{consumer} could not catch up with the outbox, the database is away; " <>
          "it tries again later: " <> cause(kind, reason)
      )

      :database_away
    else
      Logger.error(
        "consumer #{consumer} could not catch up with the outbox; it tries again later: " <>
          Exception.format(kind, reason, without_arguments(stacktrace))
      )

      :failed
    end
  end

  defp read_from(consumer, handler, feed, position, batch_size) do
    case replay(consumer, handler) do
      :ok -> read_batch(consumer, handler, feed, position, batch_size)
      :database_away -> :database_away
    end
  end

  defp read_batch(consumer, handler, feed, position, batch_size) do
    {events, horizon} = feed.list_after(position, batch_size)

    handled =
      Enum.reduce_while(events, {:ok, position}, fn event, _handled ->
        case handle(consumer, handler, event) do
          :ok -> {:cont, {:ok, Position.of(event)}}
          # Parked, it is behind the checkpoint the parking saved.
          :parked -> {:cont, {:ok, Position.of(event)}}
          {:crashed, _position} = crashed -> {:halt, crashed}
          :database_away -> {:halt, :database_away}
        end
      end)

    case handled do
      {:ok, position} when length(events) == batch_size ->
        read_from(consumer, handler, feed, position, batch_size)

      {:ok, _position} ->
        {:caught_up, horizon}

      {:crashed, _position} = crashed ->
        crashed

      :database_away ->
        :database_away
    end
  end

  # The replays a Janus admin asked for the consumer, claimed in one
  # statement so two servers side by side never both hand one on, each
  # handed to the handler again, out of the outbox's order and moving no
  # checkpoint, and its outcome reported: handled, or failed with the
  # error, which opens the record again for the Janus admin.
  defp replay(consumer, handler) do
    claimed_at = DateTime.utc_now()

    replay_each(
      consumer,
      handler,
      ParkedStreamMessages.claim_replays(consumer, claimed_at),
      claimed_at
    )
  end

  defp replay_each(_consumer, _handler, [], _claimed_at), do: :ok

  defp replay_each(consumer, handler, [claimed | rest] = unhandled, claimed_at) do
    %ClaimedReplay{event: event, replay: replay} = claimed

    try do
      :ok = handler.handle(event)
    catch
      kind, reason ->
        if database_away?(kind, reason) do
          give_back(consumer, unhandled, claimed_at, cause(kind, reason))
        else
          error = Exception.format(kind, reason, without_arguments(__STACKTRACE__))
          report_replay(consumer, event, replay, {:failed, error}, rest, handler, claimed_at)
        end
    else
      :ok -> report_replay(consumer, event, replay, :handled, rest, handler, claimed_at)
    end
  end

  defp report_replay(consumer, event, replay, outcome, rest, handler, claimed_at) do
    _reported = ParkedStreamMessages.report_replay(consumer, Position.of(event), replay, outcome)
    replay_each(consumer, handler, rest, claimed_at)
  end

  # The database away is no outcome of a replay: the replays claimed and
  # not handled yet go back unsent, so the next catch-up claims them again.
  # Should the give back fail too, they stay claimed, which nothing hands
  # on again, so the warning names them for a Janus admin to ask again.
  defp give_back(consumer, unhandled, claimed_at, cause) do
    tokens = Enum.map_join(unhandled, ", ", &Position.to_string(Position.of(&1.event)))

    Logger.warning(
      "consumer #{consumer} could not handle the replays at positions #{tokens}, the " <>
        "database is away; they are given back and handed on again later: " <> cause
    )

    try do
      :ok = ParkedStreamMessages.give_back_replays(consumer, unhandled, claimed_at)
    rescue
      error ->
        if not Feed.retryable?(error), do: reraise(error, __STACKTRACE__)

        Logger.warning(
          "consumer #{consumer} could not give back the replays at positions #{tokens}, so " <>
            "they stay claimed and nothing hands them on again: a Janus admin can ask for " <>
            "them again. " <> Exception.message(error)
        )
    end

    :database_away
  end

  defp handle(consumer, handler, %StoredEvent{} = event) do
    position = Position.of(event)

    try do
      :ok = handler.handle(event)
    catch
      kind, reason ->
        if database_away?(kind, reason),
          do: warn_database_away(consumer, event, kind, reason),
          else: report_crash(consumer, event, kind, reason, __STACKTRACE__)
    else
      :ok -> ConsumerPositions.save(consumer, position)
    end
  end

  defp report_crash(consumer, event, kind, reason, stacktrace) do
    position = Position.of(event)
    error = Exception.format(kind, reason, without_arguments(stacktrace))
    {:ok, report} = StreamCrashes.report(consumer, position, error)

    Logger.error(
      "consumer #{consumer} crashed handling the domain event at position " <>
        "#{Position.to_string(position)}, #{event.type}, envelope ID #{event.event_id}, " <>
        "crash #{report.crashes} in a row, #{what_next(report)}: " <> error
    )

    :telemetry.execute(@crash_event, %{count: 1, crashes: report.crashes}, %{
      consumer: consumer,
      position: Position.to_string(position),
      type: event.type,
      parked: report.parked
    })

    if report.parked, do: :parked, else: {:crashed, position}
  end

  defp warn_database_away(consumer, event, kind, reason) do
    Logger.warning(
      "consumer #{consumer} could not handle the domain event at position " <>
        "#{Position.to_string(Position.of(event))}, the database is away; it tries again " <>
        "later: " <> cause(kind, reason)
    )

    :database_away
  end

  defp cause(:error, exception), do: Exception.message(exception)
  defp cause(:exit, reason), do: Exception.format_exit(reason)

  defp what_next(%{parked: true}), do: "so it is parked and the consumer moves past it"
  defp what_next(%{parked: false}), do: "so it stops there and tries it again"

  # A frame's arguments can hold whatever the domain event carried: the
  # crash record and the log keep the arity only.
  defp without_arguments(stacktrace) do
    for frame <- stacktrace do
      case frame do
        {module, function, arguments, location} when is_list(arguments) ->
          {module, function, length(arguments), location}

        frame ->
          frame
      end
    end
  end

  # The database away for a moment (Postgres restarting, the pool out of
  # connections) is no bug of the handler: it is tried again, never
  # counted as a crash. DBConnection exits from a checkout, rather than
  # raising, when the pool it checks out from is gone.
  defp database_away?(:error, reason), do: is_exception(reason) and Feed.retryable?(reason)
  defp database_away?(:exit, {_reason, {DBConnection.Holder, :checkout, _args}}), do: true
  defp database_away?(_kind, _reason), do: false
end
