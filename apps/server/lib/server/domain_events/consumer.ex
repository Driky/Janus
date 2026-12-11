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

  # Emitted once per crash of a handler; ServerWeb.Telemetry counts it.
  @crash_event [:server, :domain_events, :consumer, :crash]

  @typedoc """
  How a catch-up ended: every domain event read, or stopped at a crash of
  the handler, at its position, or at the database away.
  """
  @type outcome :: :caught_up | {:crashed, Position.t()} | :database_away

  @doc """
  Hands every domain event past the checkpoint of `consumer` to `handler`,
  once.
  """
  @spec catch_up(String.t(), module(), keyword()) :: outcome()
  def catch_up(consumer, handler, options \\ []) do
    batch_size = Keyword.get(options, :batch_size, @default_batch_size)

    position =
      case ConsumerPositions.fetch(consumer) do
        {:ok, position} -> position
        :none -> Position.start()
      end

    read_from(consumer, handler, position, batch_size)
  end

  defp read_from(consumer, handler, position, batch_size) do
    :ok = replay(consumer, handler)
    {events, _horizon} = Feed.list_after(position, batch_size)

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
        read_from(consumer, handler, position, batch_size)

      {:ok, _position} ->
        :caught_up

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
    for %ClaimedReplay{event: event, replay: replay} <-
          ParkedStreamMessages.claim_replays(consumer) do
      outcome =
        try do
          :ok = handler.handle(event)
        catch
          kind, reason ->
            {:failed, Exception.format(kind, reason, without_arguments(__STACKTRACE__))}
        else
          :ok -> :handled
        end

      _reported =
        ParkedStreamMessages.report_replay(consumer, Position.of(event), replay, outcome)
    end

    :ok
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
