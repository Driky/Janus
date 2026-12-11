defmodule Server.DomainEvents.Consumer do
  @moduledoc """
  A durable consumer of the outbox that runs in the server, beside the
  domain event stream that serves the bot: it hands every domain event
  past its checkpoint to its handler (`Server.DomainEvents.ConsumerHandler`),
  in reading order, and saves its checkpoint
  (`Server.DomainEvents.ConsumerPositions.advance/2`, which never moves
  it back) after each one the handler dealt with, so a restart resumes
  after it and a crash never skips one.
  With no checkpoint yet, it reads from the start of the outbox, so the
  domain events recorded before it was deployed, within the outbox's
  retention, are handled too. An effect that must survive a crash between
  a command's commit and its dispatch is one of these, not a
  `Server.DomainEvents.Bus` handler, which that crash loses.

  ## Reading

  `catch_up/3` reads the outbox through `Server.DomainEvents.Feed`, a
  batch at a time until a batch comes back short. The process
  (`start_link/1`) catches up once it starts, whenever a command commits
  new domain events (`Feed.subscribe/1`), and every `:poll_interval` with
  no wake-up, since the wake-up is best effort. While a read says
  committed rows wait behind the visibility horizon, it reads again after
  `:held_back_retry`, twice as late each time it is still held back, up to
  the poll interval.

  ## Failures

  - **A crash of the handler** on a domain event (it raises, throws or
    exits, or returns anything but `:ok`) is reported
    (`Server.DomainEvents.StreamCrashes.report/3`), logged as an error
    naming the consumer, the position, the domain event type, its
    envelope ID and the crashes in a row, and emits
    `[:server, :domain_events, :consumer, :crash]`. The catch-up stops
    there, its checkpoint kept before it, to try it again; the third crash
    in a row there parks it
    (`Server.DomainEvents.ParkedStreamMessages`), saving the checkpoint at
    it, forward only too, and the consumer moves past it, so one poison
    row never stops it for ever. The error recorded and logged keeps the exception's module
    and a stack frame's arity, never the exception's message nor the
    frame's arguments, which can hold what the domain event carried
    (`Server.DomainEvents.Crash`).
  - **The database away** for a moment (`Feed.retryable?/1`, or an exit
    from DBConnection's checkout) is no crash: it is logged as a warning,
    and the catch-up stops, to try again. The warning gives the failure
    as a crash's banner (`Crash.format_banner/2`): the exception's module,
    or the call an exit left and its reason's shape, never the message,
    the pool, the pids or the options they hold.
  - **Anything else that fails outside the handler** (a read of the
    outbox or of the checkpoint, a save of it, a crash report) stops the
    catch-up too, logged as an error, rather than crash the process,
    which would only restart it to fail the same way.
  - **A stray message** (a reply or `:DOWN` a library call in the handler
    left behind) is ignored, logged as a warning naming its kind, never
    its content.

  A catch-up that stopped tries again after `:failure_backoff`, twice as
  late each time it stops again, up to `:max_failure_backoff`. A wake-up
  while it backs off reads nothing and leaves the backoff's timer as it
  is, so the backoff holds however busy the outbox is.

  ## Replays

  A Janus admin replays or dismisses a parked stream message of a
  consumer that runs in the server as one of the bot's
  (`Server.Release.replay_parked_stream_message/3`,
  `Server.Release.dismiss_parked_stream_message/4`): before each batch the
  consumer claims the replays asked for it
  (`ParkedStreamMessages.claim_replays/2`), hands each to its handler
  again, out of the outbox's order and moving no checkpoint, and reports
  the outcome, handled or failed with the error
  (`ParkedStreamMessages.report_replay/4`). A replay the database being
  away kept it from handling is given back unsent
  (`ParkedStreamMessages.give_back_replays/3`), for the next catch-up.
  Should the report of a replay's outcome fail, the replay, whose effect
  is applied, stays replaying with no outcome until a Janus admin asks
  for it again, logged naming it (a warning when the database is away,
  an error otherwise), and the replays claimed behind it are given back
  and the catch-up stops. Should a give back fail too, they stay claimed,
  which nothing hands on again until a Janus admin asks for them again,
  and the log names them.

  ## Options

    * `:consumer` (required): the consumer's name, under which its
      checkpoint, crash record and parked stream messages are kept; never
      an API client's name.
    * `:handler` (required): its `Server.DomainEvents.ConsumerHandler`.
    * `:batch_size`: the most domain events read at once, 100 by default.
    * `:poll_interval`: in milliseconds, 5000 by default.
    * `:held_back_retry`: in milliseconds, 50 by default.
    * `:failure_backoff`: in milliseconds, 1000 by default.
    * `:max_failure_backoff`: in milliseconds, 60000 by default.
    * `:pubsub`: the `Phoenix.PubSub` to be woken on, as in
      `Feed.subscribe/1`.
    * `:feed`: the read side of the outbox, `Server.DomainEvents.Feed`
      unless given.
    * `:parked_stream_messages`: where the replays are claimed, reported
      and given back, `Server.DomainEvents.ParkedStreamMessages` unless
      given.
  """

  use GenServer

  require Logger

  alias Server.DomainEvents.{
    ClaimedReplay,
    ConsumerPositions,
    Crash,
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

  @doc "Starts the consumer's process, which catches up at once; see the moduledoc's options."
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
      catch_up_options: Keyword.take(options, [:batch_size, :feed, :parked_stream_messages]),
      backoff: nil,
      retry_after: nil,
      timer: nil
    }

    {:ok, state, {:continue, :read}}
  end

  @impl GenServer
  def handle_continue(:read, state), do: read(state)

  # While a catch-up that stopped backs off, a wake-up reads nothing: its
  # timer, or the poll, reads what the commit announced. Members commit
  # domain events all the time, and were each wake-up to read at once, a
  # handler failing for a moment would crash three times in a row, and be
  # parked, within moments, and a database away would be read in a loop.
  @impl GenServer
  def handle_info({Feed, :appended}, %{backoff: backoff} = state) when backoff != nil do
    :ok = drain_wake_ups()
    {:noreply, state}
  end

  def handle_info({Feed, :appended}, state) do
    :ok = drain_wake_ups()
    read(state)
  end

  def handle_info({:read, token}, %{timer: %{token: token}} = state), do: read(state)

  # A timer a read by a wake-up replaced, whose message was already sent.
  def handle_info({:read, _stale_timer}, state), do: {:noreply, state}

  # The handler runs in this process, so a stray reply or :DOWN a library
  # call left behind can reach it: crashing would restart the consumer,
  # counting toward the restart intensity of the supervisor it shares with
  # the endpoint. The warning names the message's kind, never its content,
  # which can hold what a domain event carried.
  def handle_info(message, state) do
    Logger.warning(
      "consumer #{state.consumer} ignored a message it does not expect, " <> kind_of(message)
    )

    {:noreply, state}
  end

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

  defp kind_of(message)
       when is_tuple(message) and tuple_size(message) > 0 and
              is_atom(elem(message, 0)),
       do: "a tuple tagged " <> inspect(elem(message, 0))

  defp kind_of(message) when is_atom(message), do: inspect(message)
  defp kind_of(message) when is_tuple(message), do: "a tuple of #{tuple_size(message)} elements"
  defp kind_of(message) when is_map(message), do: "a map"
  defp kind_of(message) when is_list(message), do: "a list"
  defp kind_of(message) when is_binary(message), do: "a binary"
  defp kind_of(_message), do: "a term of another type"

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
  and the replays a Janus admin asked for it, once, and says how it ended
  (see the moduledoc). Takes `:batch_size`, `:feed` and
  `:parked_stream_messages`.
  """
  @spec catch_up(String.t(), module(), keyword()) :: outcome()
  def catch_up(consumer, handler, options \\ []) do
    batch_size = Keyword.get(options, :batch_size, @default_batch_size)

    sources = %{
      feed: Keyword.get(options, :feed, Feed),
      parked: Keyword.get(options, :parked_stream_messages, ParkedStreamMessages)
    }

    try do
      position =
        case ConsumerPositions.fetch(consumer) do
          {:ok, position} -> position
          :none -> Position.start()
        end

      read_from(consumer, handler, sources, position, batch_size)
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
          Crash.format_without_arguments(kind, reason, stacktrace)
      )

      :failed
    end
  end

  defp read_from(consumer, handler, sources, position, batch_size) do
    case replay(consumer, handler, sources.parked) do
      :ok -> read_batch(consumer, handler, sources, position, batch_size)
      :database_away -> :database_away
      :failed -> :failed
    end
  end

  defp read_batch(consumer, handler, sources, position, batch_size) do
    {events, horizon} = sources.feed.list_after(position, batch_size)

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
        read_from(consumer, handler, sources, position, batch_size)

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
  defp replay(consumer, handler, parked) do
    claimed_at = DateTime.utc_now()
    replays = %{parked: parked, claimed_at: claimed_at}
    replay_each(consumer, handler, parked.claim_replays(consumer, claimed_at), replays)
  end

  defp replay_each(_consumer, _handler, [], _replays), do: :ok

  defp replay_each(consumer, handler, [claimed | rest] = unhandled, replays) do
    %ClaimedReplay{event: event, replay: replay} = claimed

    try do
      :ok = handler.handle(event)
    catch
      kind, reason ->
        if database_away?(kind, reason) do
          give_back(consumer, unhandled, replays, {:database_away, cause(kind, reason)})
        else
          error = Crash.format_without_arguments(kind, reason, __STACKTRACE__)
          report_replay(consumer, event, replay, {:failed, error}, rest, handler, replays)
        end
    else
      :ok -> report_replay(consumer, event, replay, :handled, rest, handler, replays)
    end
  end

  defp report_replay(consumer, event, replay, outcome, rest, handler, replays) do
    position = Position.of(event)

    try do
      replays.parked.report_replay(consumer, position, replay, outcome)
    catch
      kind, reason ->
        {level, why, failure, stopped} =
          if database_away?(kind, reason),
            do: {:warning, ", the database is away", cause(kind, reason), :database_away},
            else:
              {:error, "", Crash.format_without_arguments(kind, reason, __STACKTRACE__), :failed}

        Logger.log(
          level,
          "consumer #{consumer} handed the replay at position #{Position.to_string(position)} " <>
            "to its handler but could not report how it went#{why}, so it stays replaying " <>
            "with no outcome until a Janus admin asks for it again: " <> failure
        )

        give_back_rest(consumer, rest, replays, stopped)
    else
      _reported -> replay_each(consumer, handler, rest, replays)
    end
  end

  # The replay whose outcome went unreported had its effect, so it is not
  # given back; only those claimed behind it are.
  defp give_back_rest(_consumer, [], _replays, stopped), do: stopped

  defp give_back_rest(consumer, rest, replays, stopped) do
    :database_away = give_back(consumer, rest, replays, :stopped_before)
    stopped
  end

  # The database away is no outcome of a replay, and the replays behind
  # one whose outcome went unreported were never handed on: the replays
  # claimed and not handled yet go back unsent, so the next catch-up
  # claims them again, and the warning says which of the two it was.
  # Should the give back fail too, the database away (raised, or an exit
  # from DBConnection's checkout, a warning) or anything else (an error),
  # they stay claimed, which nothing hands on again until a Janus admin
  # asks for them again, so the log names them, and the catch-up stops.
  defp give_back(consumer, unhandled, replays, why) do
    tokens = Enum.map_join(unhandled, ", ", &Position.to_string(Position.of(&1.event)))

    try do
      :ok = replays.parked.give_back_replays(consumer, unhandled, replays.claimed_at)
    catch
      kind, reason ->
        {level, failure} =
          if database_away?(kind, reason),
            do: {:warning, cause(kind, reason)},
            else: {:error, Crash.format_without_arguments(kind, reason, __STACKTRACE__)}

        Logger.log(
          level,
          "consumer #{consumer} could not give back the replays at positions #{tokens}, so " <>
            "they stay claimed and nothing hands them on again until a Janus admin asks for " <>
            "them again: " <> failure
        )
    else
      :ok ->
        Logger.warning(unhandled_given_back(consumer, tokens, why))
    end

    :database_away
  end

  defp unhandled_given_back(consumer, tokens, {:database_away, cause}),
    do:
      "consumer #{consumer} could not handle the replays at positions #{tokens}, the " <>
        "database is away; they are given back and handed on again later: " <> cause

  defp unhandled_given_back(consumer, tokens, :stopped_before),
    do:
      "consumer #{consumer} did not hand the replays at positions #{tokens} to its " <>
        "handler, as it stopped at the replay before them; they are given back and " <>
        "handed on again later"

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
      # Forward only: two servers side by side during a rolling deploy
      # both run the consumer, and the one that lags behind must not move
      # the checkpoint back, before a row the other one parked. Every save
      # of a consumer that runs in the server keeps a later checkpoint,
      # this one and the parking's (`StreamCrashes.report/3`), so the
      # checkpoint never moves back by construction, not by timing.
      :ok -> ConsumerPositions.advance(consumer, position)
    end
  end

  defp report_crash(consumer, event, kind, reason, stacktrace) do
    position = Position.of(event)
    error = Crash.format_without_arguments(kind, reason, stacktrace)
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

  # Formatted as a crash's banner is, never with the exception's message
  # nor the exit's terms: a checkout's exit carries the pool, the caller's
  # pid and the pool's options.
  defp cause(kind, reason), do: Crash.format_banner(kind, reason)

  defp what_next(%{parked: true}), do: "so it is parked and the consumer moves past it"
  defp what_next(%{parked: false}), do: "so it stops there and tries it again"

  # The database away for a moment (Postgres restarting, the pool out of
  # connections) is no bug of the handler: it is tried again, never
  # counted as a crash. DBConnection exits from a checkout, rather than
  # raising, when the pool it checks out from is gone.
  defp database_away?(:error, reason), do: is_exception(reason) and Feed.retryable?(reason)
  defp database_away?(:exit, {_reason, {DBConnection.Holder, :checkout, _args}}), do: true
  defp database_away?(_kind, _reason), do: false
end
