defmodule Server.DomainEvents.FrozenEvents do
  @moduledoc """
  The frozen Events of the outbox's durable consumers: an Event whose
  domain events a consumer holds back, because a critical handler of that
  consumer (one with a one-time effect that later handlers depend on, such
  as a direct message) failed on one of them, in
  `domain_events.frozen_events`, at most one frozen record per consumer and
  Event. The logic a Janus admin uses lives here and in
  `Server.DomainEvents.ParkedStreamMessages`, so that the `bin/server eval`
  functions of `Server.Release` and a later web screen share it.

  The stream messages held back for a frozen Event are parked stream
  messages of the reason `"held"`, tied to it, so that retention, the
  fold, the listing, replay and dismissal keep working for them. Its
  **head** is its open or replaying held stream message with the lowest
  Event version, then the lowest position: only the head is ever replayed
  or dismissed, the others wait in the Event's order, the order its
  versions give, so the Event's domain events are handled once, in the
  order the Event changed.

  - **Freeze** (`freeze/4`, `freezeEvent`): the consumer's critical handler
    failed on the stream message at a position: the Event's frozen record
    is found (one an overlapping consumer created) or created, the stream
    message parked as a held stream message of it and the consumer's checkpoint
    saved at its position, so the consumer moves past it, in one
    transaction; once it committed, a warning names the Event, the stream
    message and the error, and
    `[:server, :domain_events, :frozen_event, :frozen]` is emitted, with
    the cause `critical_failure` in its metadata. A new frozen Event has
    its first retry due after `:first_retry_delay`, and its cause is
    `critical_failure`, as is that of a frozen record found; the freeze's
    instant is kept as the one it became a critical failure
    (`critical_failure_at`), the alert's clock, unless the record found
    has one already (a record frozen for order has none, and gets it).
  - **Hold** (`hold/3`, `holdStreamMessage`): a later stream message of an
    Event frozen for the consumer is parked as a held stream message of it, behind
    its head, and the checkpoint saved at it. For an Event not frozen for
    the consumer, the server checks itself whether the stream message is
    early (`Server.DomainEvents.Feed.early/1`: a domain event of its Event
    with a lower Event version comes later in the outbox's order), never
    taking the consumer's word for it: an early one **freezes the Event for
    order**, finding or creating its frozen record with the cause
    `out_of_order`, its first retry due at once, and holds it back the same
    way, in one transaction and with the same lock order; once it
    committed, an info line names the Event, the Event version held and
    the one awaited, and `[:server, :domain_events, :frozen_event, :frozen]`
    is emitted with the cause `out_of_order`. One neither frozen for nor
    early is left to the consumer to handle (`:not_frozen`).
  - **Readiness**: the retry job and the resume replay a head only once no
    outbox row of its Event with a lower Event version lies past the
    consumer's checkpoint: the consumer has reached every lower version,
    so it held, parked or dealt with it. A head not ready yet is not
    retried, which is no failed retry and no gap of the retry schedule:
    it waits for the consumer, however long it takes; the resume leaves
    its next retry due at once, for the retry job to replay it once it is
    ready.

  A freeze or a hold naming another Event than the one the outbox row at
  the position is about is refused (`t:other_event/0`), so a stream
  message is never tied to another Event's frozen record; when the row is
  gone, the consumer's word is taken.
  - **Retry** (`retry_due/3`, run by `Server.DomainEvents.FrozenEventRetries`):
    the head of each frozen Event whose next retry is due is replayed, as a
    parked stream message is, asked for by `automatic_retry/0`; the
    consumer's stream claims the replay once, so overlapping consumers
    never both get it. A held stream message whose replay was sent more
    than `:stuck_replay_timeout` ago without an outcome is asked for again,
    with a warning that it may be handled twice, whether it is the head or
    one a lagging overlapping bot held below it since. A held stream
    message whose replay cannot be asked for (its outbox row deleted by
    hand) opens again with why, with a warning, and fails as its replay
    would (a counted retry, unless asked for now): its next retry is due
    on the schedule, and the Janus admin is alerted as of any frozen Event
    (see Alert). A frozen Event
    with no next retry and no replay in flight gets its next retry
    scheduled, with a warning, so none is left with nothing driving it.
  - **Retry now** (`retry_now/3`, `retryFrozenEvent`): the consumer
    repaired what the head failed on outside the stream (the bot drew
    the Event's forum post from a setup card), so the frozen record's
    next retry is made due now, with it locked, when no held stream
    message of it is replaying (its head is then open), and the retry
    job asks for the head's replay at its next tick, asked for by
    `retry_asked_for/0`: the job stays the one path that asks for
    replays, so the head it replays is the one of the lowest Event
    version, and only once it is ready, as any retry's. An ask on a head
    not ready yet waits, kept, until the consumer reached its lower
    versions: replaying it sooner would hand it on before them. That
    replay is no automatic retry: it does not count in `retries`, and
    should it fail, its outcome does not grow the delay (the next retry
    is due after the delay the unchanged count gives, from then); should
    it be handled, the resume goes on as after any retry. So a consumer
    asking again and again costs at most one replay each time, never
    escalates the backoff, and never brings the alert forward, which runs
    from the instant the freeze became a critical failure whatever the
    retries do. A replay of the head that sets the next retry
    before the job asked for it (a Janus admin's) spends the ask. An
    Event not frozen, or one whose replay is in flight, is left as it
    is. Logged at info.
  - **Outcome** (`after_outcome/4`, from
    `Server.DomainEvents.ParkedStreamMessages.report_replay/5`): handled,
    the next held stream message is replayed at once, asked for by `resume/0`, its
    retries starting over, or, when none is left, the Event resumes
    (logged at info, `[:server, :domain_events, :frozen_event, :resumed]`)
    and the consumer's stream sends it a resume notice (`event: resumed`,
    `claim_resumes/2`). Failed, the next retry is due after the last delay
    doubled, up to `:max_retry_delay`, without a limit on the count (the
    same delay, from then, after a retry asked for now): 30 seconds, then
    1, 2, 4 and 8 minutes, then every 10 minutes with the defaults. A
    failed replay of an Event frozen for order turns its cause into
    `critical_failure`, and keeps that instant as the one its freeze
    became a critical failure (`critical_failure_at`, never moved once
    set), so its retry schedule and alert are those of a critical failure
    from then on. An outcome alerts nobody.
  - **Alert** (`retry_due/3`, in the same run, at the same `now`): once a
    freeze has been a critical failure for `:alert_after` (10 minutes),
    counted from `critical_failure_at` (the freeze for a critical failure
    itself, or the failure that turned a freeze for order), whatever the
    retries did (none failed, one in flight and stuck, retries asked for
    now, many failed), the retry job alerts the Janus admin, once per
    frozen Event: in a transaction of its own, its frozen record locked
    and found due again under the lock, `alerted_at` set, then, once
    committed, an error log naming the Event, how long the freeze has
    been a critical failure, its head, the held stream message whose
    replay failed when one did, the last error and the commands, and
    `[:server, :domain_events, :frozen_event, :alert]`, the telemetry
    event to alert on. No column records when a replay failed, so the
    held stream message named as the one whose replay failed is, of the
    Event's open or replaying held stream messages with a
    `last_replay_error`, the one whose record changed last
    (`updated_at`). That names the wrong one only when two of them carry
    a failed replay's error and the one that failed first was written
    since the other failed, for another reason: a crash parked at its
    position, or a replay of it asked for, sent, or given back by a
    stream that could not send it. The head and the last error stay
    right. Two server nodes running the job at once alert
    once. An Event frozen for order only is out of the alert, and a
    resumed one is never alerted; frozen again, it has a new frozen
    record with its own alert. With the job's interval of 5 seconds, the
    alert lands within `:alert_after` and 5 seconds of the critical
    failure, under the 15 minutes within which the Janus admin hears of
    a lasting freeze.
  - **Failures of a retry or an alert** (`retry_due/3`): one frozen
    record's retry or alert that fails (a write a constraint refuses on a
    record edited by hand, say), other than with the database away, is
    logged as an error and the run goes on with the others; it rolled
    back, so it is due again at the next run, 5 seconds later. The
    throttle keeps an entry per error of each retry or alert: a failure
    with an error it holds no entry of is logged in full with its stack
    trace; one with an error it holds is logged as one short line at most
    once per `:repeated_failure_log_interval`, counting the failures since
    that error's full log, so it never buries the alert, even when the
    failure alternates between errors. At each failure it forgets the
    other errors whose last failure is an interval old or more. The retry
    job keeps what it logged in memory
    (`Server.DomainEvents.FailureLogThrottle`), the retries and alerts
    apart, and drops a record's once its retry or alert went through or
    it is no longer due or frozen.
  - **Frozen, for its organizers** (`frozen?/1`): only an Event frozen
    after a critical failure; one frozen for order only resumes as soon as
    the consumer reached its lower versions, and nothing failed.
  - **Dismissal** of the head by a Janus admin goes on with the resume as a
    handled replay does (`after_closed/2`); a replay or dismissal of a held
    record behind the head is refused (`require_head/2`), and so is a
    Janus admin's replay of a head not ready yet, naming the lower Event
    version awaited (`require_ready_head/2`), which they may dismiss.

  Every write that touches a frozen Event (freeze, hold, outcome, retry,
  retry now, alert, dismissal, replay, parking a crash) takes its locks
  in one order (the alert takes the frozen record's alone): the frozen
  record first, then the consumer's checkpoint, then
  its crash record, then the parked record. A freeze and a hold save the checkpoint
  before they park; a crash report
  (`Server.DomainEvents.StreamCrashes`) locks the frozen record of a held
  position and the checkpoint before it counts the crash. The checkpoint's
  lock is an advisory one keyed on the consumer
  (`Server.DomainEvents.ConsumerPositions.lock/1`), which exists before
  the consumer saved a checkpoint, so two overlapping consumers never wait
  on each other in a circle, with or without a checkpoint row. Which
  frozen Event a parked record is held for is read before
  that frozen record is locked, so `lock_of_held/2` reads it again once it
  is, and starts over when a hold changed it in between; a write that then
  locks a record held for a frozen Event it did not lock starts its
  transaction over. So a hold racing the last replay's outcome either
  lands before it, and is replayed next, or finds the Event resumed, and
  is answered `:not_frozen`.

  The retry schedule and the alert are set in `config/config.exs`
  (`config :janus_server, Server.DomainEvents.FrozenEvents`):
  `:first_retry_delay`, 30 seconds; `:max_retry_delay`, 10 minutes, so
  no two retries are more than 10 minutes and the job's interval apart;
  `:alert_after`, 10 minutes; and `:stuck_replay_timeout`, 10 minutes.
  Each, plus the job's interval, stays under 15 minutes; nothing checks
  it at boot. `:repeated_failure_log_interval`, 10 minutes as
  `:max_retry_delay`, is how often a retry or alert failing the same way
  is logged again, as a short line; it bounds nothing.
  """

  import Ecto.Query

  require Logger

  alias Server.DomainEvents.{
    ConsumerPositions,
    FailureLogThrottle,
    Feed,
    FrozenEventRow,
    OutboxRow,
    ParkedStreamMessageRow,
    ParkedStreamMessages,
    Position,
    StoredEvent
  }

  alias Server.Repo

  # Emitted once per stream message that froze its Event, or found it
  # frozen, after a critical failure or for order, with the cause in its
  # metadata; ServerWeb.Telemetry counts it.
  @frozen_event [:server, :domain_events, :frozen_event, :frozen]

  # Why an Event is frozen: a critical handler failed, or the consumer met
  # an early stream message of it.
  @critical_failure "critical_failure"
  @out_of_order "out_of_order"

  # Who asks for the replays of the automatic retry, of a retry a
  # consumer asked for now, and of the held records after the head as the
  # Event resumes.
  @automatic_retry "automatic retry"
  @retry_asked_for "retry asked for"
  @resume "resume"

  # Emitted once per frozen Event whose freeze has been a critical failure
  # for :alert_after; ServerWeb.Telemetry counts it, and it is the one to
  # alert on.
  @alert_event [:server, :domain_events, :frozen_event, :alert]

  # Emitted once per frozen Event that resumed, with how long it was frozen
  # in ms; ServerWeb.Telemetry counts it.
  @resumed_event [:server, :domain_events, :frozen_event, :resumed]

  # The retry schedule's defaults, which config/config.exs sets too: the
  # first retry this long after the freeze, in ms.
  @default_first_retry_delay 30_000
  # The longest delay between two retries, in ms.
  @default_max_retry_delay 600_000

  # How long a freeze has been a critical failure when the Janus admin is
  # alerted, in ms.
  @default_alert_after 600_000

  # How long a head's replay sent may go without an outcome before the
  # retry job asks for it again, in ms.
  @default_stuck_replay_timeout 600_000

  # How long the retry and alert transactions of the retry job wait for a
  # lock: a frozen record another transaction holds longer (one left open
  # in a console, say) then fails with lock_not_available, that Event's
  # failure alone, logged and skipped, well before the Repo's query
  # timeout (15 seconds), whose DBConnection.ConnectionError reads as the
  # database away and would end the run, holding back the retries and
  # alerts of the other frozen Events.
  @lock_timeout "3s"

  # How many times lock_of_held/2 starts over when the frozen Event a
  # record is held for changes while it reads it.
  @lock_attempts 3

  # How often the same failure of one frozen record's retry or alert,
  # repeating, is logged again as a short line, in ms.
  @default_repeated_failure_log_interval 600_000

  # Enough doublings for a delay of 1 ms to pass any cap a timestamp holds.
  @max_doublings 64

  @doc """
  Freezes the Event `event_id` for `consumer`, whose critical handler
  failed with `error` on the stream message at `position`: finds the
  Event's frozen record, or creates it, and parks the stream message as a
  held stream message of it, and saves the consumer's checkpoint at `position`, so
  that it resumes after it, in one transaction.
  """
  @spec freeze(String.t(), Position.t(), Ecto.UUID.t(), String.t()) ::
          {:ok, FrozenEventRow.t()} | {:error, other_event()}
  def freeze(consumer, %Position{} = position, event_id, error)
      when is_binary(consumer) and is_binary(error) do
    with :ok <- require_about(position, event_id) do
      {:ok, {frozen, held, notices}} =
        Repo.transact(fn ->
          now = DateTime.utc_now()
          frozen = lock_or_create(consumer, event_id, now, @critical_failure)
          :ok = ConsumerPositions.save(consumer, position)
          {held, notices} = ParkedStreamMessages.hold(consumer, position, frozen.id, error)
          {:ok, {frozen, held, notices}}
        end)

      :ok = ParkedStreamMessages.announce_notices(held, notices)
      :ok = announce_frozen(frozen, held)
      {:ok, frozen}
    end
  end

  @typedoc """
  Why a freeze or a hold was refused: the outbox row at the position is
  about another Event, the one named (nil for a domain event about no
  Event), than the consumer said.
  """
  @type other_event :: {:other_event, Ecto.UUID.t() | nil}

  # The consumer names the Event, but the outbox row at the position says
  # which Event its stream message is about: a mismatch would tie it to
  # another Event's frozen record. A row gone (deleted by hand: the
  # consumer's checkpoint holds retention back from it) says nothing, so the
  # consumer's word is taken, and the parking warns the row is missing.
  defp require_about(position, event_id) do
    query =
      from row in OutboxRow,
        where:
          row.transaction_id == ^position.transaction_id and row.sequence == ^position.sequence,
        select: row.payload

    with %{} = payload <- Repo.one(query),
         about = StoredEvent.about_event(payload),
         false <- about == normalized(event_id) do
      {:error, {:other_event, about}}
    else
      _same_or_gone -> :ok
    end
  end

  defp normalized(event_id) do
    case Ecto.UUID.cast(event_id) do
      {:ok, normalized} -> normalized
      :error -> event_id
    end
  end

  @doc """
  Holds back the stream message at `position` of `consumer`, about the
  Event `event_id`, when that Event is frozen for the consumer: parks it as
  a held stream message of the frozen Event and saves the consumer's checkpoint at
  `position`, in one transaction with the frozen record locked, and answers
  `{:ok, :held}`. When the Event is not frozen for the consumer, it
  checks itself whether the stream message is early (`Feed.early/1`: an
  outbox row of its Event with a lower Event version lies at a later
  position), never trusting the consumer: if so, it freezes the Event for
  order, creating its frozen record with the cause `out_of_order`, its
  first retry due at once, parks the stream message as held and saves the
  checkpoint, in the same transaction, logs at info, emits the frozen
  telemetry event and answers `{:ok, :held}`. Otherwise (the Event resumed
  since the consumer learnt it was frozen, and the stream message is not
  early) it changes nothing and answers `{:ok, :not_frozen}`: the
  consumer then handles the stream message as any other.
  """
  @spec hold(String.t(), Position.t(), Ecto.UUID.t()) ::
          {:ok, :held | :not_frozen} | {:error, other_event()}
  def hold(consumer, %Position{} = position, event_id) when is_binary(consumer) do
    with :ok <- require_about(position, event_id) do
      {:ok, answer} = Repo.transact(fn -> hold_if_frozen(consumer, position, event_id) end)

      case answer do
        {:held, held, notices, frozen_for_order} ->
          :ok = ParkedStreamMessages.announce_notices(held, notices)
          :ok = announce_frozen_for_order(frozen_for_order, held)
          {:ok, :held}

        :not_frozen ->
          {:ok, :not_frozen}
      end
    end
  end

  defp hold_if_frozen(consumer, position, event_id) do
    case lock_frozen(consumer, event_id) do
      nil ->
        hold_if_early(consumer, position, event_id)

      %FrozenEventRow{} = frozen ->
        {held, notices} = hold_locked(consumer, position, frozen)
        {:ok, {:held, held, notices, :none}}
    end
  end

  # An Event not frozen for the consumer is frozen for order when the
  # stream message is early: the server checks it itself, never trusting
  # the consumer's word.
  defp hold_if_early(consumer, position, event_id) do
    case Feed.early(position) do
      {:early, event_version, awaited} ->
        frozen = lock_or_create(consumer, event_id, DateTime.utc_now(), @out_of_order)
        {held, notices} = hold_locked(consumer, position, frozen)
        {:ok, {:held, held, notices, {frozen, event_version, awaited}}}

      :in_order ->
        {:ok, :not_frozen}
    end
  end

  defp hold_locked(consumer, position, frozen) do
    :ok = ConsumerPositions.save(consumer, position)
    ParkedStreamMessages.hold(consumer, position, frozen.id, nil)
  end

  # After the commit, as a freeze's warning. Expected whenever two commands
  # on one Event raced, so at info.
  defp announce_frozen_for_order(:none, _held), do: :ok

  defp announce_frozen_for_order({frozen, event_version, awaited}, held) do
    token = Position.to_string(Position.of(held))

    Logger.info(
      "froze Event #{frozen.event_id} for order for consumer #{frozen.consumer}: the stream " <>
        "message at position #{token} carries Event version #{event_version}, read before " <>
        "Event version #{awaited}, which comes later in the stream. The consumer holds back " <>
        "the Event's stream messages until the lower versions are dealt with, then they are " <>
        "replayed in the Event's order"
    )

    emit_frozen(frozen, held, @out_of_order)
  end

  # The Event's frozen record for the consumer, locked, so that a hold, a
  # freeze, an outcome, the retry job and a dismissal touching it take
  # turns; or nil when the Event is not frozen for the consumer.
  defp lock_frozen(consumer, event_id) do
    query =
      from frozen in FrozenEventRow,
        where:
          frozen.consumer == ^consumer and frozen.event_id == ^event_id and
            frozen.status == "frozen",
        lock: "FOR UPDATE"

    Repo.one(query)
  end

  # After the commit, never inside the transaction: a rollback would leave
  # a warning about an Event never frozen.
  defp announce_frozen(frozen, held) do
    consumer = frozen.consumer
    token = Position.to_string(Position.of(held))

    Logger.warning(
      "froze Event #{frozen.event_id} for consumer #{consumer}: a critical handler failed on " <>
        "the stream message at position #{token} (#{held.type}, envelope ID " <>
        "#{held.envelope_id}): #{held.error}. The consumer holds back the Event's later " <>
        "stream messages until this one is handled, #{next_retry(frozen)}. List the frozen " <>
        ~s|Events with bin/server eval 'Server.Release.frozen_events("#{consumer}")'|
    )

    emit_frozen(frozen, held, @critical_failure)
  end

  # The cause of this freeze, not the record's: a freeze for order of an
  # Event frozen after a critical failure leaves the record's as it is.
  defp emit_frozen(frozen, held, cause) do
    :telemetry.execute(@frozen_event, %{count: 1}, %{
      consumer: frozen.consumer,
      event_id: frozen.event_id,
      cause: cause,
      position: Position.to_string(Position.of(held)),
      type: held.type,
      envelope_id: held.envelope_id
    })
  end

  # A frozen Event found frozen already may have no next retry: a retry of
  # its head is replaying, and its outcome sets the next one should it fail.
  defp next_retry(%FrozenEventRow{next_retry_at: nil}),
    do: "a retry of its head being in flight"

  defp next_retry(%FrozenEventRow{next_retry_at: next_retry_at}),
    do: "retried from #{DateTime.to_iso8601(next_retry_at)}"

  @doc """
  Asks for the next retry of the Event `event_id`, frozen for `consumer`,
  now: in one transaction with its frozen record locked, the next retry
  is set to `now` when no held stream message of it is replaying, so the
  retry job asks for its head's replay at its next tick, as
  `retry_asked_for/0` (`{:ok, :retry_due}`, logged at info once
  committed), once the head is ready, as for any retry: an ask on a head
  whose Event has a lower Event version past the consumer's checkpoint
  waits until the consumer reached it. That replay is no automatic
  retry: the retry count is kept when it is asked for, and should it
  fail, the next retry is due after the delay the unchanged count gives;
  the alert stays due `:alert_after` past the instant the freeze became
  a critical failure, whatever such retries do. An Event not frozen for
  the consumer
  (`{:ok, :not_frozen}`) or one whose replay is in flight, whose outcome
  sets the next retry (`{:ok, :replay_in_flight}`), is left as it is.
  """
  @spec retry_now(String.t(), Ecto.UUID.t(), DateTime.t()) ::
          {:ok, :retry_due | :not_frozen | :replay_in_flight}
  def retry_now(consumer, event_id, %DateTime{} = now \\ DateTime.utc_now())
      when is_binary(consumer) do
    {:ok, answer} =
      Repo.transact(fn -> {:ok, retry_frozen_now(lock_frozen(consumer, event_id), now)} end)

    :ok = announce_retry_now(answer, consumer, event_id, now)
    {:ok, answer}
  end

  # After the commit, never inside the transaction.
  defp announce_retry_now(:retry_due, consumer, event_id, now) do
    Logger.info(
      "asked for the next retry of Event #{event_id} of consumer #{consumer} now: it is due at " <>
        "#{DateTime.to_iso8601(now)}, so the retry job asks for the replay of its head at its " <>
        "next tick once the head is ready"
    )
  end

  defp announce_retry_now(_nothing_to_do, _consumer, _event_id, _now), do: :ok

  defp retry_frozen_now(nil, _now), do: :not_frozen

  # With no held stream message replaying, the head is open. While one
  # is, its outcome sets the next retry or goes on with the resume, so
  # one replay of a frozen Event is ever in flight.
  defp retry_frozen_now(%FrozenEventRow{} = frozen, now) do
    if replay_in_flight?(frozen.id) do
      :replay_in_flight
    else
      frozen
      |> Ecto.Changeset.change(next_retry_at: now, retry_asked_at: now, updated_at: now)
      |> Repo.update!()

      :retry_due
    end
  end

  @typedoc """
  A frozen Event as the listing gives it: its record, its head (nil only
  for a frozen Event whose held stream messages were all closed outside the
  resume, which the resume never leaves), how many stream messages it
  holds back, open or replaying, and when the retry job alerts the Janus
  admin of it: `:alert_after` past the instant its freeze became a
  critical failure, nil for an Event frozen for order, out of the alert.
  The record's `alerted_at` says whether it did already.
  """
  @type listed :: %{
          frozen: FrozenEventRow.t(),
          head: ParkedStreamMessageRow.t() | nil,
          held: non_neg_integer(),
          alert_due_at: DateTime.t() | nil
        }

  @doc """
  The frozen Events, in the order of their consumers and when they froze,
  each with its head and how many stream messages it holds back, logged at
  info with how many. Option `:consumer`: only that consumer's.
  """
  @spec list(keyword()) :: [listed()]
  def list(options \\ []) do
    query =
      from frozen in FrozenEventRow,
        where: frozen.status == "frozen",
        order_by: [frozen.consumer, frozen.frozen_at, frozen.id]

    {query, whose} =
      case Keyword.fetch(options, :consumer) do
        {:ok, consumer} ->
          {where(query, [frozen], frozen.consumer == ^consumer), "of consumer #{consumer}"}

        :error ->
          {query, "of every consumer"}
      end

    listed =
      for frozen <- Repo.all(query) do
        %{
          frozen: frozen,
          head: head(frozen.id),
          held: held_count(frozen.id),
          alert_due_at: alert_due_at(frozen)
        }
      end

    Logger.info("listed #{length(listed)} frozen Events #{whose}")
    listed
  end

  defp alert_due_at(%FrozenEventRow{critical_failure_at: nil}), do: nil

  defp alert_due_at(%FrozenEventRow{critical_failure_at: critical_failure_at}),
    do: DateTime.add(critical_failure_at, setting(:alert_after), :millisecond)

  defp held_count(frozen_id) do
    Repo.aggregate(
      from(parked in ParkedStreamMessageRow,
        where: parked.frozen_event_id == ^frozen_id and parked.status in ["open", "replaying"]
      ),
      :count
    )
  end

  @doc """
  Whether the Event `event_id` is frozen for any consumer after a critical
  failure: a consumer holds back its domain events behind a failed
  critical handler, so its organizers are told its updates are paused. An
  Event frozen for order only is not: nothing failed, and it resumes as
  soon as the consumer reached its lower versions.
  """
  @spec frozen?(Ecto.UUID.t()) :: boolean()
  def frozen?(event_id) do
    Repo.exists?(
      from frozen in FrozenEventRow,
        where:
          frozen.event_id == ^event_id and frozen.status == "frozen" and
            frozen.cause == @critical_failure
    )
  end

  @doc """
  The Events frozen for `consumer`, by their IDs: the domain event stream
  reads them once per batch, and sends a stream message about one of them
  as `event: held`.
  """
  @spec frozen_event_ids(String.t()) :: MapSet.t(Ecto.UUID.t())
  def frozen_event_ids(consumer) when is_binary(consumer) do
    from(frozen in FrozenEventRow,
      where: frozen.consumer == ^consumer and frozen.status == "frozen",
      select: frozen.event_id
    )
    |> Repo.all()
    |> MapSet.new()
  end

  # One statement claims every resume notice not sent yet, so two streams
  # of one consumer (the old and the new bot of a deploy) never both send
  # one: the second waits for the first's row lock, then finds it sent.
  @claim_resumes """
  UPDATE domain_events.frozen_events SET resume_sent_at = $2, updated_at = $2
  WHERE consumer = $1 AND status = 'resumed' AND resume_sent_at IS NULL
  RETURNING id, event_id
  """

  @doc """
  Claims the resume notices of `consumer` not sent yet, marking them sent
  at `claimed_at`, and returns the IDs of their frozen records and Events,
  for the consumer's stream to send each once as `event: resumed`. The
  stream gives back what it could not write with `give_back_resumes/3`.
  """
  @spec claim_resumes(String.t(), DateTime.t()) :: [{pos_integer(), Ecto.UUID.t()}]
  def claim_resumes(consumer, claimed_at \\ DateTime.utc_now()) when is_binary(consumer) do
    %{rows: rows} = Repo.query!(@claim_resumes, [consumer, claimed_at])
    for [id, event_id] <- Enum.sort(rows), do: {id, Ecto.UUID.cast!(event_id)}
  end

  @doc """
  Gives back the resume notices of `consumer` among `unsent`, which its
  stream claimed at `claimed_at` and could not write, the client having
  gone: they turn unsent again, so the consumer's next stream sends them.
  """
  @spec give_back_resumes(String.t(), [{pos_integer(), Ecto.UUID.t()}], DateTime.t()) :: :ok
  def give_back_resumes(_consumer, [], _claimed_at), do: :ok

  def give_back_resumes(consumer, unsent, claimed_at) do
    ids = Enum.map(unsent, fn {id, _event_id} -> id end)

    {_given_back, _rows} =
      Repo.update_all(
        from(frozen in FrozenEventRow,
          where:
            frozen.consumer == ^consumer and frozen.id in ^ids and
              frozen.resume_sent_at == ^claimed_at
        ),
        set: [resume_sent_at: nil, updated_at: DateTime.utc_now()]
      )

    :ok
  end

  @doc """
  Who asks for the replays of the automatic retry, in a parked stream
  message's `replay_requested_by`: a fixed marker, not a Janus admin.
  """
  @spec automatic_retry() :: String.t()
  def automatic_retry, do: @automatic_retry

  @doc """
  Who asks for the replay of a retry a consumer asked for now
  (`retry_now/3`), in a parked stream message's `replay_requested_by`: a
  fixed marker, not a Janus admin.
  """
  @spec retry_asked_for() :: String.t()
  def retry_asked_for, do: @retry_asked_for

  @doc """
  Runs the retry job once, at `now`: asks for the replay of the head of
  each frozen Event whose next retry is due and whose head is open, as
  the automatic retry, counting it, or, when a consumer asked for that
  retry now, as `retry_asked_for/0`, counting none, and clears the next
  retry, which the replay's outcome sets again should it fail. It also
  asks again for the replay of any held stream message of a frozen Event
  sent more than `:stuck_replay_timeout` ago and still without an
  outcome: the consumer that got it stopped before it reported it. A
  replay that cannot be asked for (its outbox row is gone) fails as its
  replay would, counted unless asked for now: the held stream message
  opens again with why, and the next retry is set, as after a failed
  one. A frozen Event with no next retry and no replay in flight gets
  its next retry scheduled, as after a failed one. Each frozen Event is
  retried in a transaction of its own, with its frozen record locked,
  and the replay is asked for only while the head is still open, so
  several server nodes never ask twice for one. Once any was asked for,
  it wakes the streams. Then it alerts the Janus admin of each frozen
  Event whose freeze has been a critical failure for `:alert_after` at
  `now` and that was not alerted yet, once, each in a transaction of its
  own with its frozen record locked, logging and emitting each alert as
  soon as its own transaction commits; an announcement that fails then
  is logged as an error saying the alert committed but was not
  announced, since no later run finds it due again. A frozen Event whose retry or
  alert fails is logged as an error, naming its frozen record, Event and
  consumer, with the stack trace, and tried again at the next run,
  while the run goes on with the others; a lock one of them waits for
  more than 3 seconds (another transaction holding its frozen record)
  is such a failure. The database away
  (`Server.DomainEvents.Feed.retryable?/1`) fails them all, so it raises
  at once. Returns how many replays it asked for.

  It is a single run with no memory of earlier runs: every failure is
  logged in full. The retry job runs `retry_due/3`, which throttles the
  log of a failure that repeats.

  Options: `:pubsub`, as `Server.DomainEvents.ParkedStreamMessages.replay/4`
  takes it.
  """
  @spec retry_due(DateTime.t(), keyword()) :: non_neg_integer()
  def retry_due(%DateTime{} = now, options \\ []) do
    {requested, _throttle} = retry_due(now, FailureLogThrottle.new(), options)
    requested
  end

  @doc """
  Runs the retry job once, at `now`, as `retry_due/2` does, with
  `throttle`, what the job remembers of the failures it logged at its
  earlier runs (`Server.DomainEvents.FailureLogThrottle`), and returns
  how many replays it asked for, with the throttle for its next run.

  A frozen record's retry or alert that fails is logged in full, with
  its stack trace, when its error has no entry in the throttle for that
  retry or alert. The throttle keeps an entry per error, and forgets an
  error at the next failure once its last failure is
  `:repeated_failure_log_interval` (10 minutes) old or more. While an
  error with an entry repeats, it is logged as one short line at most
  once per interval, at its first failure at or after that interval past
  that error's last line, or at once when `now` is before that last line
  (the wall clock stepped back): it names the retry or the
  alert, the frozen record, its Event and consumer, the exception's
  module, when it was logged in full and how many times it failed since,
  and has no stack trace. Retries and alerts are throttled apart. The
  throttle returned holds only the retries and alerts that failed in
  this run: one that went through, or is no longer due or no longer
  frozen, is dropped, and its next failure is logged in full. A run
  that raises returns no throttle: the caller keeps the one it had, so
  a failure the run logged before it raised is logged again at the next
  run, in full or as its short line, and at each run while every run
  raises, its count stuck; such runs never reach the alerts. The
  instants are the run's `now`.
  """
  @spec retry_due(DateTime.t(), FailureLogThrottle.t(), keyword()) ::
          {non_neg_integer(), FailureLogThrottle.t()}
  def retry_due(%DateTime{} = now, throttle, options) do
    throttle = FailureLogThrottle.start_run(throttle)
    stuck_before = DateTime.add(now, -setting(:stuck_replay_timeout), :millisecond)

    due =
      Repo.all(
        from frozen in FrozenEventRow,
          as: :frozen,
          where:
            frozen.status == "frozen" and
              (frozen.next_retry_at <= ^now or
                 exists(
                   from parked in ParkedStreamMessageRow,
                     where:
                       parked.frozen_event_id == parent_as(:frozen).id and
                         parked.status == "replaying" and
                         parked.replay_sent_at <= ^stuck_before
                 ) or
                 (is_nil(frozen.next_retry_at) and
                    not exists(
                      from parked in ParkedStreamMessageRow,
                        where:
                          parked.frozen_event_id == parent_as(:frozen).id and
                            parked.status == "replaying"
                    ))),
          order_by: frozen.id,
          select: map(frozen, [:id, :event_id, :consumer])
      )

    # Each retry's warning is logged as soon as its own transaction
    # commits, as each alert is announced: a later one that fails with the
    # database away cannot lose it. Outside isolated/5, so a warning that
    # raises is never reported as a retry that failed.
    {retried, throttle} =
      Enum.map_reduce(due, throttle, fn frozen, throttle ->
        frozen
        |> isolated(:retry, now, throttle, fn -> retry(frozen.id, now, stuck_before) end)
        |> tap(fn {retried, _throttle} -> warn_retried(retried) end)
      end)

    requested = Enum.count(retried, &requested?/1)
    if requested > 0, do: :ok = ParkedStreamMessages.wake_streams(options)
    throttle = alert_due(now, throttle)
    {requested, FailureLogThrottle.end_run(throttle)}
  end

  # One frozen Event's retry or alert that fails is logged, and the run
  # goes on with the others: one that fails the same way at every run (a
  # write a constraint refuses on a row edited by hand, say) never holds
  # back the others, nor the alert, the safety net for it. Its rollback
  # leaves it due at the next run, so the throttle keeps that repeated
  # failure from logging a stack trace every 5 seconds, which would bury
  # the alert. The database away fails every one of them, so that failure
  # ends the run, which the retry job reports once, as a warning, and
  # runs again; it never reaches the throttle.
  defp isolated(frozen, kind, now, throttle, fun) do
    {fun.(), throttle}
  rescue
    error ->
      if Feed.retryable?(error), do: reraise(error, __STACKTRACE__)

      {verdict, throttle} =
        FailureLogThrottle.failed(
          throttle,
          {frozen.id, kind},
          error,
          now,
          setting(:repeated_failure_log_interval)
        )

      :ok = log_failure(verdict, frozen, kind, error, __STACKTRACE__)
      {:failed, throttle}
  end

  defp log_failure(:full, frozen, kind, error, stacktrace) do
    Logger.error(
      "the #{kind} of the frozen record #{frozen.id} of Event #{frozen.event_id} for " <>
        "consumer #{frozen.consumer} failed; the retry job goes on with the other frozen " <>
        "Events and tries it again at its next run: " <>
        Exception.format(:error, error, stacktrace)
    )
  end

  defp log_failure({:repeated, logged_in_full_at, failures_since}, frozen, kind, error, _stack) do
    Logger.error(
      "the #{kind} of the frozen record #{frozen.id} of Event #{frozen.event_id} for " <>
        "consumer #{frozen.consumer} still fails, with the same #{inspect(error.__struct__)} " <>
        "as logged in full at #{DateTime.to_iso8601(logged_in_full_at)}: " <>
        count_text(failures_since, "failure") <> " since"
    )
  end

  defp log_failure(:quiet, _frozen, _kind, _error, _stacktrace), do: :ok

  # Alerts each frozen Event whose freeze has been a critical failure for
  # :alert_after at `now` and that was not alerted yet: each is marked
  # alerted in a transaction of its own, with its frozen record locked as
  # retry/3 locks it, and found due again once it is, so several server
  # nodes running the job at once alert once. Only the frozen record is
  # locked, the first lock of the lock order. Each alert is announced as
  # soon as its own transaction commits: a later one that fails cannot
  # lose it, and no later run finds it due again.
  defp alert_due(now, throttle) do
    alert_before = DateTime.add(now, -setting(:alert_after), :millisecond)

    due =
      Repo.all(
        from frozen in alerts_due(alert_before),
          order_by: frozen.id,
          select: map(frozen, [:id, :event_id, :consumer])
      )

    Enum.reduce(due, throttle, &alert_isolated(&1, alert_before, now, &2))
  end

  # Only the transaction is isolated: once it committed, the alert is no
  # longer tried again, whatever its announcement does.
  defp alert_isolated(frozen, alert_before, now, throttle) do
    case isolated(frozen, :alert, now, throttle, fn -> alert(frozen.id, alert_before, now) end) do
      {:failed, throttle} ->
        throttle

      {alerted, throttle} ->
        :ok = announce_committed(alerted)
        throttle
    end
  end

  # The alert committed: no later run finds it due again, so an
  # announcement that raises is logged as an alert recorded but never
  # announced, not as one tried again, and the run goes on.
  defp announce_committed(alerted) do
    announce_alert(alerted)
  rescue
    error ->
      {frozen, _head, _failed} = alerted

      Logger.error(
        "the Janus admin's alert of Event #{frozen.event_id}, frozen for consumer " <>
          "#{frozen.consumer}, committed, but its announcement failed, and no later run " <>
          "announces it; list the frozen Events with bin/server eval " <>
          ~s|'Server.Release.frozen_events("#{frozen.consumer}")': | <>
          Exception.format(:error, error, __STACKTRACE__)
      )
  end

  defp alert(frozen_id, alert_before, now) do
    {:ok, alerted} =
      Repo.transact(fn ->
        :ok = limit_lock_waits()

        query =
          from frozen in alerts_due(alert_before),
            where: frozen.id == ^frozen_id,
            lock: "FOR UPDATE"

        case Repo.one(query) do
          nil ->
            {:ok, nil}

          %FrozenEventRow{} = frozen ->
            alerted =
              frozen
              |> Ecto.Changeset.change(alerted_at: now, updated_at: now)
              |> Repo.update!()

            {:ok, {alerted, head(frozen_id), failed_held(frozen_id)}}
        end
      end)

    alerted
  end

  # The open frozen records whose freeze has been a critical failure since
  # `alert_before` or earlier, not alerted yet. An Event frozen for order
  # has no instant of critical failure: it is out of the alert until a
  # replay of it fails.
  defp alerts_due(alert_before) do
    from frozen in FrozenEventRow,
      where:
        frozen.status == "frozen" and frozen.cause == @critical_failure and
          is_nil(frozen.alerted_at) and frozen.critical_failure_at <= ^alert_before
  end

  # Another server node alerted it first, or it resumed meanwhile.
  defp announce_alert(nil), do: :ok

  # After the commit, never inside the transaction: a rollback would leave
  # an alert about an Event the next run alerts again. It names the head,
  # the only held stream message a Janus admin replays or dismisses.

  defp announce_alert({frozen, head, failed}) do
    consumer = frozen.consumer

    critical_failure_for =
      DateTime.diff(frozen.alerted_at, frozen.critical_failure_at, :millisecond)

    Logger.error(
      "Event #{frozen.event_id} is frozen for consumer #{consumer} since " <>
        "#{DateTime.to_iso8601(frozen.frozen_at)}, after a critical failure since " <>
        "#{DateTime.to_iso8601(frozen.critical_failure_at)} " <>
        "(#{duration_text(critical_failure_for)}): the consumer holds back the Event's stream " <>
        "messages behind its head, #{alert_head_text(head, failed)}; last error: " <>
        "#{frozen.last_error || head_error(head)}. #{retries_text(frozen.retries)}, at most " <>
        "#{duration_text(setting(:max_retry_delay))} apart. " <>
        "Find out why and fix it, then " <> alert_commands(consumer, head)
    )

    measurements = %{
      count: 1,
      retries: frozen.retries,
      critical_failure_duration: critical_failure_for
    }

    :telemetry.execute(@alert_event, measurements, alert_metadata(frozen, head))
  end

  defp retries_text(1), do: "1 automatic retry so far, and the retries go on"
  defp retries_text(retries), do: "#{retries} automatic retries so far, and they go on"

  defp alert_metadata(frozen, nil), do: %{consumer: frozen.consumer, event_id: frozen.event_id}

  defp alert_metadata(frozen, head) do
    %{
      consumer: frozen.consumer,
      event_id: frozen.event_id,
      position: Position.to_string(Position.of(head)),
      type: head.type,
      envelope_id: head.envelope_id
    }
  end

  defp alert_head_text(nil, _failed), do: "none open"

  defp alert_head_text(%ParkedStreamMessageRow{} = head, failed),
    do: "the #{held_text(head)}" <> alert_failed_text(head, failed)

  # Which held stream message's replay failed, when one did: the head's,
  # or that of one a lagging overlapping bot held the head below since.
  defp alert_failed_text(_head, nil), do: ""
  defp alert_failed_text(%ParkedStreamMessageRow{id: id}, %{id: id}), do: ", whose replay failed"

  defp alert_failed_text(_head, failed),
    do: "; the replay that failed was of the #{held_text(failed)}"

  defp held_text(held) do
    "held stream message at position #{Position.to_string(Position.of(held))} " <>
      "(#{held.type}, envelope ID #{held.envelope_id})"
  end

  # The frozen Event's open or replaying held stream message whose replay
  # failed last, or nil when no replay of them failed: a failed replay
  # keeps its error on its record, and of those the one whose record
  # changed last is taken, since no column records when a replay failed.
  # Only the head is ever replayed, so that is the one that failed last;
  # once a lagging overlapping bot held one below it, the new head has no
  # failed replay yet. The moduledoc says when updated_at misleads.
  defp failed_held(frozen_id) do
    Repo.one(
      from parked in ParkedStreamMessageRow,
        where:
          parked.frozen_event_id == ^frozen_id and parked.status in ["open", "replaying"] and
            not is_nil(parked.last_replay_error),
        order_by: [desc: parked.updated_at, desc: parked.id],
        limit: 1
    )
  end

  # The critical handler's error of a freeze no replay failed after, or
  # none, for a frozen record left with no open held stream message.
  defp head_error(nil), do: "none recorded"
  defp head_error(%ParkedStreamMessageRow{error: error}), do: error

  defp alert_commands(consumer, nil) do
    ~s|list the frozen Events with bin/server eval 'Server.Release.frozen_events("#{consumer}")'|
  end

  defp alert_commands(consumer, head) do
    head_token = Position.to_string(Position.of(head))

    "list the frozen Events with bin/server eval " <>
      ~s|'Server.Release.frozen_events("#{consumer}")', replay the head with bin/server | <>
      ~s|eval 'Server.Release.replay_parked_stream_message("#{consumer}", "#{head_token}", | <>
      ~s|"<Janus admin>")' or dismiss it with bin/server eval | <>
      ~s|'Server.Release.dismiss_parked_stream_message("#{consumer}", "#{head_token}", | <>
      ~s|"<Janus admin>", "<reason>")'|
  end

  # A duration in ms as a Janus admin reads it, in whole minutes from a
  # minute on.
  defp duration_text(ms) when ms >= 60_000, do: count_text(div(ms, 60_000), "minute")
  defp duration_text(ms), do: count_text(div(ms, 1_000), "second")

  defp count_text(1, unit), do: "1 #{unit}"
  defp count_text(count, unit), do: "#{count} #{unit}s"

  defp retry(frozen_id, now, stuck_before) do
    {:ok, retried} =
      Repo.transact(fn ->
        :ok = limit_lock_waits()

        query =
          from frozen in FrozenEventRow,
            where: frozen.id == ^frozen_id and frozen.status == "frozen",
            lock: "FOR UPDATE"

        case Repo.one(query) do
          nil ->
            {:ok, :not_due}

          %FrozenEventRow{} = frozen ->
            {:ok, retry_frozen(frozen, now, stuck_before)}
        end
      end)

    retried
  end

  # For the rest of the transaction it runs in, a lock waited for longer
  # than @lock_timeout fails with lock_not_available.
  defp limit_lock_waits do
    _set = Repo.query!("SET LOCAL lock_timeout = '#{@lock_timeout}'")
    :ok
  end

  # The bot that got a replay stopped before it reported the outcome: that
  # replay is asked for again, whether its held stream message is the head
  # or one a lagging overlapping bot held below it since.
  defp retry_frozen(frozen, now, stuck_before) do
    case stuck_replay(frozen.id, stuck_before) do
      %ParkedStreamMessageRow{} = stuck ->
        request_retry(frozen, stuck, now, {:stuck, stuck, frozen})

      nil ->
        retry_head(frozen, head(frozen.id), now)
    end
  end

  # Nothing drives a frozen Event with no next retry and no replay in
  # flight: a path that opened its held stream message again without
  # setting the next retry (a replay its stream claimed and could not send)
  # leaves it so. Its next retry is scheduled, as after a failed one.
  defp retry_head(
         %FrozenEventRow{next_retry_at: nil} = frozen,
         %ParkedStreamMessageRow{status: "open"},
         now
       ) do
    scheduled =
      frozen
      |> Ecto.Changeset.change(
        next_retry_at: DateTime.add(now, retry_delay(frozen.retries), :millisecond),
        updated_at: now
      )
      |> Repo.update!()

    {:scheduled, scheduled}
  end

  # A head not ready yet is not due: it is no failed retry, and no gap of
  # the schedule.
  defp retry_head(frozen, %ParkedStreamMessageRow{status: "open"} = head, now) do
    due? = frozen.next_retry_at != nil and DateTime.compare(frozen.next_retry_at, now) != :gt

    if due? and ready?(frozen, head),
      do: request_retry(frozen, head, now, :requested),
      else: :not_due
  end

  # A replay not sent yet, or sent lately: its outcome sets the next retry,
  # should it fail.
  defp retry_head(_frozen, _head, _now), do: :not_due

  # Whether the head of `frozen` may be replayed: no outbox row of its
  # Event with a lower Event version lies past the consumer's checkpoint
  # (the start, for a consumer without one), so the consumer has reached
  # every lower version, which it then held, parked or dealt with. Until
  # then, replaying the head would hand it on before a lower version.
  defp ready?(frozen, head), do: awaited_version(frozen, head) == nil

  # The lowest Event version of the outbox rows of the Event of `frozen`
  # below the version of `head` that lie past the consumer's checkpoint,
  # the one the consumer is to reach next, or nil once there is none.
  # Read from the outbox's index on the Event and its version alone,
  # which holds each row's position (an index-only scan): it stops at
  # the first lower version past the checkpoint, and walks every lower
  # version once the consumer has reached them all, unless the planner
  # walks the rows past the checkpoint instead, when those are fewer.
  defp awaited_version(_frozen, %ParkedStreamMessageRow{event_version: nil}), do: nil

  defp awaited_version(frozen, %ParkedStreamMessageRow{event_version: event_version}) do
    checkpoint =
      case ConsumerPositions.fetch(frozen.consumer) do
        {:ok, position} -> position
        :none -> Position.start()
      end

    Repo.one(
      from row in OutboxRow,
        where:
          row.payload_event_id == ^frozen.event_id and
            row.event_version < ^event_version and
            fragment(
              "(?, ?) > (?::xid8, ?)",
              row.transaction_id,
              row.sequence,
              ^checkpoint.transaction_id,
              ^checkpoint.sequence
            ),
        select: min(row.event_version)
    )
  end

  # The frozen Event's held stream message with the lowest position whose
  # replay was sent at or before stuck_before and has no outcome yet.
  defp stuck_replay(frozen_id, stuck_before) do
    Repo.one(
      from parked in ParkedStreamMessageRow,
        where:
          parked.frozen_event_id == ^frozen_id and parked.status == "replaying" and
            parked.replay_sent_at <= ^stuck_before,
        order_by: [parked.transaction_id, parked.sequence],
        limit: 1
    )
  end

  defp request_retry(frozen, head, now, retried) do
    {requested_by, counts} = asker(frozen, head, retried)

    case ParkedStreamMessages.request_held_replay(head, requested_by, now) do
      {:ok, _replaying} ->
        frozen
        |> Ecto.Changeset.change(
          retries: frozen.retries + counts,
          next_retry_at: nil,
          retry_asked_at: nil,
          updated_at: now
        )
        |> Repo.update!()

        retried

      # Its outbox row is gone (deleted by hand: retention keeps it): it
      # fails as its replay would, a counted retry unless asked for now. It
      # opens again with why, so a stuck replay is not found stuck again at
      # the next tick, and the head and schedule rules take over; the
      # retries go on, on the schedule, and the alert comes by time, as for
      # any frozen Event, until the Janus admin dismisses it.
      {:error, refusal} ->
        why = why_not_replayed(refusal)
        reopened = ParkedStreamMessages.reopen_unreplayable(head, why, now)

        counted =
          frozen
          |> Ecto.Changeset.change(
            retries: frozen.retries + counts,
            retry_asked_at: nil,
            updated_at: now
          )
          |> Repo.update!()

        followup = after_outcome(counted, reopened, {:failed, why}, now)
        head_position = frozen.id |> head() |> Position.of()
        {:unreplayable, reopened, frozen, why, head_position, followup}
    end
  end

  # Who asks for the replay, and how many automatic retries it counts: a
  # due retry a consumer asked for now (retry_now/3) is no automatic retry,
  # so repeated asks never grow the delay.
  # A stuck replay asked for again is an automatic retry, whoever asked
  # for the one stuck. While no retry of the frozen Event counted yet, the
  # first replay of a head nothing failed on (no critical handler's error,
  # no crash, no failed replay) is no retry either: the head of an Event
  # frozen for order, or a next head the resume found not ready, which it
  # would have asked for as a resume had it been ready. It goes out as a
  # resume, so a failure of it starts the schedule from no retry. Once
  # retries counted, the schedule of the failures goes on.
  defp asker(%FrozenEventRow{retry_asked_at: %DateTime{}}, _head, :requested),
    do: {@retry_asked_for, 0}

  defp asker(
         %FrozenEventRow{retries: 0},
         %ParkedStreamMessageRow{replays: 0, error: nil, crashes: nil, last_replay_error: nil},
         :requested
       ),
       do: {@resume, 0}

  defp asker(_frozen, _head, _retried), do: {@automatic_retry, 1}

  # After the commit: the replay sent may still be handled by a consumer
  # that is slow rather than stopped.
  defp warn_retried({:stuck, stuck, frozen}) do
    Logger.warning(
      "asked again for the replay of a held stream message of Event #{frozen.event_id} of " <>
        "consumer #{frozen.consumer}, the one at position " <>
        "#{Position.to_string(Position.of(stuck))}: its replay was sent at " <>
        "#{DateTime.to_iso8601(stuck.replay_sent_at)} and has no outcome yet, so the consumer " <>
        "may have stopped while it handled it, and may handle it twice"
    )
  end

  defp warn_retried({:unreplayable, held, frozen, why, head_position, followup}) do
    token = Position.to_string(Position.of(held))

    dismiss =
      "bin/server eval " <>
        ~s|'Server.Release.dismiss_parked_stream_message("#{frozen.consumer}", "#{token}", | <>
        ~s|"<Janus admin>", "<reason>")'|

    Logger.warning(
      "cannot replay the held stream message at position #{token} of Event " <>
        "#{frozen.event_id} of consumer #{frozen.consumer}: #{why}. It is open again, and the " <>
        "Event stays frozen, retried on the schedule. " <>
        dismiss_advice(Position.of(held), head_position, dismiss)
    )

    announce_followup(followup, [])
  end

  defp warn_retried({:scheduled, frozen}) do
    Logger.warning(
      "Event #{frozen.event_id} of consumer #{frozen.consumer} is frozen with no retry " <>
        "scheduled and no replay in flight: its next retry is due at " <>
        "#{DateTime.to_iso8601(frozen.next_retry_at)}"
    )
  end

  defp warn_retried(_retried), do: :ok

  defp dismiss_advice(head_position, head_position, dismiss),
    do: "It is the head: dismiss it with #{dismiss}"

  # Only the head is dismissed, and the head below may be handled well: it
  # is retried first, and this one waits its turn.
  defp dismiss_advice(_held_position, head_position, dismiss) do
    "It is not the head: the head is the stream message at position " <>
      "#{Position.to_string(head_position)}, which is retried first. Once this one is the " <>
      "head, dismiss it with #{dismiss}"
  end

  # The head changed under the frozen record's lock: only a crash parked at
  # its position (a consumer that crashed while it held it back) does that.
  defp why_not_replayed(:changed), do: "it changed while the retry asked for it"
  defp why_not_replayed(refusal), do: ParkedStreamMessages.why_refused(refusal)

  defp requested?(:requested), do: true
  defp requested?({:stuck, _head, _frozen}), do: true
  defp requested?(_not_requested), do: false

  @doc """
  Who asks for the replays of the held stream messages after the head, as the
  Event resumes: a fixed marker, not a Janus admin.
  """
  @spec resume() :: String.t()
  def resume, do: @resume

  @doc """
  The frozen record of the held stream message of `consumer` at `position`,
  locked, or nil for a record that is not held, or whose Event is not
  frozen any more. `Server.DomainEvents.ParkedStreamMessages` and
  `Server.DomainEvents.StreamCrashes` call it first in each transaction
  that writes a parked record, so that every write touching a frozen Event
  locks it first.

  Which frozen Event the record is held for is read before that frozen
  record is locked, so it is read again once it is: a hold committed in
  between (a lagging overlapping consumer's, tying the record to the
  Event's new frozen record) makes it start over, up to
  #{@lock_attempts} times, and then raise. A record found not held may
  still turn held once this returns: the caller checks that when it locks
  the record.
  """
  @spec lock_of_held(String.t(), Position.t()) :: FrozenEventRow.t() | nil
  def lock_of_held(consumer, %Position{} = position),
    do: lock_of_held(consumer, position, @lock_attempts)

  defp lock_of_held(consumer, position, attempts_left) do
    seen = held_for(consumer, position)

    locked =
      seen &&
        Repo.one(from frozen in FrozenEventRow, where: frozen.id == ^seen, lock: "FOR UPDATE")

    case held_for(consumer, position) do
      ^seen ->
        if locked && locked.status == "frozen", do: locked

      _changed when attempts_left > 1 ->
        lock_of_held(consumer, position, attempts_left - 1)

      _changed ->
        raise "the frozen Event the parked stream message at position " <>
                "#{Position.to_string(position)} of consumer #{consumer} is held for changed " <>
                "#{@lock_attempts} times while it was read: try again"
    end
  end

  # The frozen Event the record at the position is held for, or nil.
  defp held_for(consumer, position) do
    Repo.one(
      from parked in ParkedStreamMessageRow,
        where:
          parked.consumer == ^consumer and
            parked.transaction_id == ^position.transaction_id and
            parked.sequence == ^position.sequence and parked.reason == "held",
        select: parked.frozen_event_id
    )
  end

  @doc """
  Follows a crash parked at the held stream message `parked` of `frozen`,
  locked, in the caller's transaction, at `now`: parking it opened it
  again and dropped its replay, if one was in flight, so when it is the
  head and the frozen Event has no next retry and no other held stream
  message replaying, the next retry is set, as after a failed one; or
  nothing would drive the frozen Event again. While another is replaying,
  its outcome sets the next retry or goes on with the resume, so one
  replay of a frozen Event is ever in flight. A crash parked at no
  held stream message of a frozen Event (`frozen` nil) follows nothing.
  """
  @spec after_crash_parked(FrozenEventRow.t() | nil, ParkedStreamMessageRow.t(), DateTime.t()) ::
          :ok
  def after_crash_parked(nil, _parked, _now), do: :ok

  def after_crash_parked(%FrozenEventRow{next_retry_at: nil} = frozen, parked, now) do
    if head(frozen.id).id == parked.id and not replay_in_flight?(frozen.id) do
      frozen
      |> Ecto.Changeset.change(
        next_retry_at: DateTime.add(now, retry_delay(frozen.retries), :millisecond),
        updated_at: now
      )
      |> Repo.update!()
    end

    :ok
  end

  def after_crash_parked(%FrozenEventRow{}, _parked, _now), do: :ok

  # Whether a held stream message of the frozen Event is replaying: one
  # replay of a frozen Event is in flight at a time, and its outcome sets
  # the next retry, or goes on with the resume.
  defp replay_in_flight?(frozen_id) do
    Repo.exists?(
      from parked in ParkedStreamMessageRow,
        where: parked.frozen_event_id == ^frozen_id and parked.status == "replaying"
    )
  end

  @doc """
  Locks the frozen record of the held stream message of `consumer` at
  `position`, in the caller's transaction, as `require_head/2` does, for a
  Janus admin's replay: answers as it does, and also refuses the head
  while it is not ready, `{:error, {:not_ready, awaited_version}}`, while
  an outbox row of its Event with a lower Event version lies past the
  consumer's checkpoint, `awaited_version` the lowest of them. A replay
  then would hand the head on before that lower version; the retry job
  replays it once the consumer reached it. A dismissal needs no readiness,
  and takes `require_head/2`.
  """
  @spec require_ready_head(String.t(), Position.t()) ::
          {:ok, FrozenEventRow.t() | nil}
          | {:error,
             {:not_head, Position.t()} | {:closed, String.t()} | {:not_ready, pos_integer()}}
  def require_ready_head(consumer, %Position{} = position) do
    case require_head(consumer, position) do
      {:ok, %FrozenEventRow{} = frozen} ->
        case awaited_version(frozen, held_at(frozen, consumer, position)) do
          nil -> {:ok, frozen}
          awaited_version -> {:error, {:not_ready, awaited_version}}
        end

      answer ->
        answer
    end
  end

  @doc """
  Locks the frozen record of the held stream message of `consumer` at `position`,
  in the caller's transaction, and answers `{:ok, frozen}` when that
  record is its frozen Event's head, `{:ok, nil}` when it is no held stream message
  of a frozen Event, `{:error, {:closed, status}}` when it is closed
  already, whichever is the head now, and `{:error, {:not_head, head}}`,
  with the head's position, otherwise: only the head is ever replayed or
  dismissed.
  """
  @spec require_head(String.t(), Position.t()) ::
          {:ok, FrozenEventRow.t() | nil}
          | {:error, {:not_head, Position.t()} | {:closed, String.t()}}
  def require_head(consumer, %Position{} = position) do
    case lock_of_held(consumer, position) do
      nil ->
        {:ok, nil}

      %FrozenEventRow{} = frozen ->
        frozen |> held_at(consumer, position) |> require_open_head(frozen)
    end
  end

  # A closed held stream message is refused as closed before it is
  # compared with the head: another may be the head by now, or none, and
  # the Janus admin needs to hear that this one is done.
  defp require_open_head(%ParkedStreamMessageRow{status: status}, _frozen)
       when status in ["replayed", "dismissed"],
       do: {:error, {:closed, status}}

  # An open or replaying held stream message is a candidate for the head
  # itself, so its frozen Event has one.
  defp require_open_head(%ParkedStreamMessageRow{} = held, frozen) do
    head_position = frozen.id |> head() |> Position.of()

    if head_position == Position.of(held),
      do: {:ok, frozen},
      else: {:error, {:not_head, head_position}}
  end

  defp held_at(frozen, consumer, position) do
    Repo.one!(
      from parked in ParkedStreamMessageRow,
        where:
          parked.consumer == ^consumer and
            parked.transaction_id == ^position.transaction_id and
            parked.sequence == ^position.sequence and parked.frozen_event_id == ^frozen.id
    )
  end

  @typedoc """
  What a frozen Event did after a held stream message's outcome, for
  `announce_followup/2` once the transaction committed.
  """
  @opaque followup ::
            :none
            | :next_requested
            | {:resumed, FrozenEventRow.t()}

  @doc """
  Follows the outcome of the replay of `settled`, a held stream message of
  `frozen`, locked, in the caller's transaction: once it was handled, asks at once for the
  replay of the next held stream message, as the resume, its retries starting
  over, or, when none is left, resumes the frozen Event; once it failed,
  keeps the error and sets the next retry, the last delay doubled, up to
  `:max_retry_delay` (the delay the unchanged count gives after a retry
  asked for now, which counts none); a failed replay makes the cause
  `"critical_failure"`, that of an Event frozen for order included,
  starting the alert's clock (`critical_failure_at`) when it had none.
  It alerts nobody: the retry job does, by time (`retry_due/3`).
  Returns what to announce with `announce_followup/2` once the
  transaction committed. A record whose Event is not frozen (`frozen` nil)
  follows nothing.
  """
  @spec after_outcome(
          FrozenEventRow.t() | nil,
          ParkedStreamMessageRow.t(),
          :handled | {:failed, String.t()},
          DateTime.t()
        ) :: followup()
  def after_outcome(nil, _settled, _outcome, _now), do: :none

  def after_outcome(%FrozenEventRow{} = frozen, _settled, :handled, now),
    do: after_closed(frozen, now)

  def after_outcome(%FrozenEventRow{} = frozen, _settled, {:failed, error}, now) do
    # The next retry is set again, so a retry asked for now and overtaken
    # by this replay (a Janus admin's) is spent: the next one is automatic.
    frozen
    |> Ecto.Changeset.change(
      cause: @critical_failure,
      critical_failure_at: frozen.critical_failure_at || now,
      last_error: error,
      next_retry_at: DateTime.add(now, retry_delay(frozen.retries), :millisecond),
      retry_asked_at: nil,
      updated_at: now
    )
    |> Repo.update!()

    :none
  end

  @doc """
  Goes on with the resume of `frozen`, locked, once its head closed, its
  replay handled or a Janus admin dismissed it, in the caller's
  transaction: asks at once for the replay of the next held stream message, as the
  resume, its retries starting over, or resumes the frozen Event when none
  is left. Returns what to announce with `announce_followup/2`. A record
  whose Event is not frozen (`frozen` nil) follows nothing.
  """
  @spec after_closed(FrozenEventRow.t() | nil, DateTime.t()) :: followup()
  def after_closed(nil, _now), do: :none

  def after_closed(%FrozenEventRow{} = frozen, now) do
    case head(frozen.id) do
      %ParkedStreamMessageRow{status: "open"} = next ->
        request_next(frozen, next, now)

      # A held stream message below a replaying one (held by a lagging
      # overlapping bot) closed: the replay in flight is left to its
      # outcome, which goes on with the resume.
      %ParkedStreamMessageRow{status: "replaying"} ->
        :none

      nil ->
        resumed =
          frozen
          |> Ecto.Changeset.change(
            status: "resumed",
            resumed_at: now,
            next_retry_at: nil,
            retry_asked_at: nil,
            updated_at: now
          )
          |> Repo.update!()

        {:resumed, resumed}
    end
  end

  # The next held stream message's retries start over, and a retry asked
  # for now of the head closed is spent. Should its replay be refused (its
  # outbox row deleted by hand), it waits for its first retry, which warns
  # of it, rather than fail the outcome of the head. One not ready yet (a
  # lower Event version of its Event still past the consumer's checkpoint)
  # is due at once, for the retry job to replay as soon as it is ready.
  defp request_next(frozen, next, now) do
    {next_retry_at, followup} =
      if ready?(frozen, next), do: request_next_replay(next, now), else: {now, :none}

    frozen
    |> Ecto.Changeset.change(
      retries: 0,
      next_retry_at: next_retry_at,
      retry_asked_at: nil,
      updated_at: now
    )
    |> Repo.update!()

    followup
  end

  defp request_next_replay(next, now) do
    case ParkedStreamMessages.request_held_replay(next, @resume, now) do
      {:ok, _replaying} -> {nil, :next_requested}
      {:error, _refusal} -> {DateTime.add(now, retry_delay(0), :millisecond), :none}
    end
  end

  # The first delay, doubled for each automatic retry of the head so far,
  # at most the cap: 30 s, 1, 2, 4 and 8 minutes, then 10 minutes, for as
  # long as the Event stays frozen. Every delay to a next retry is one of
  # these, the first included, so none is ever longer than the cap. The
  # doublings stop once past the cap, so a long freeze does not compute
  # ever larger powers of two.
  defp retry_delay(retries) do
    first = setting(:first_retry_delay)
    cap = setting(:max_retry_delay)
    doublings = min(retries, @max_doublings)
    min(first * Integer.pow(2, doublings), cap)
  end

  @doc """
  Announces what `after_outcome/4` did, once its transaction committed:
  wakes the streams when it asked for a replay, and, once the Event
  resumed, logs it at info, emits
  `[:server, :domain_events, :frozen_event, :resumed]` and wakes the
  streams, which send the consumer the resume notice. Takes `:pubsub` as
  `Server.DomainEvents.ParkedStreamMessages.replay/4` does.
  """
  @spec announce_followup(followup(), keyword()) :: :ok
  def announce_followup(:none, _options), do: :ok
  def announce_followup(:next_requested, options), do: wake(options)
  # The stream sends the resume notice, so the consumer redraws the Event:
  # woken, it sends it at once.
  def announce_followup({:resumed, resumed}, options) do
    frozen_for = DateTime.diff(resumed.resumed_at, resumed.frozen_at, :millisecond)

    Logger.info(
      "resumed Event #{resumed.event_id} for consumer #{resumed.consumer}, frozen since " <>
        "#{DateTime.to_iso8601(resumed.frozen_at)} (#{frozen_for} ms): every stream message " <>
        "held back for it was handled or dismissed"
    )

    :telemetry.execute(@resumed_event, %{count: 1, duration: frozen_for}, %{
      consumer: resumed.consumer,
      event_id: resumed.event_id
    })

    wake(options)
  end

  # `wake: false` for a caller whose PubSub reaches no running server, such
  # as bin/server eval: the streams then poll.
  defp wake(options) do
    if Keyword.get(options, :wake, true),
      do: ParkedStreamMessages.wake_streams(options),
      else: :ok
  end

  # The frozen Event's head: its open or replaying held stream message with
  # the lowest Event version, then the lowest position (a record whose
  # outbox row was gone when it was held has no version, and comes last).
  # Only the head is ever replayed or dismissed; the others wait in the
  # Event's order, the order in which it changed, whatever the stream's.
  defp head(frozen_id) do
    Repo.one(
      from parked in ParkedStreamMessageRow,
        where: parked.frozen_event_id == ^frozen_id and parked.status in ["open", "replaying"],
        order_by: [
          asc_nulls_last: parked.event_version,
          asc: parked.transaction_id,
          asc: parked.sequence
        ],
        limit: 1
    )
  end

  # One statement finds the Event's frozen record, created by an overlapping
  # bot maybe, or creates it, and locks it either way. A new one frozen
  # after a critical failure has its first retry due after the first delay;
  # one frozen for order at once, since the retry job replays its head only
  # once the lower versions are dealt with. One found keeps its schedule,
  # which is its head's; a critical failure makes its cause
  # critical_failure, while a freeze for order leaves the cause it has.
  defp lock_or_create(consumer, event_id, now, cause) do
    row = %FrozenEventRow{
      consumer: consumer,
      event_id: event_id,
      status: "frozen",
      cause: cause,
      frozen_at: now,
      critical_failure_at: if(cause == @critical_failure, do: now),
      retries: 0,
      next_retry_at: first_retry_at(cause, now),
      updated_at: now
    }

    Repo.insert!(row,
      on_conflict: found(cause, now),
      conflict_target: {:unsafe_fragment, "(consumer, event_id) WHERE status = 'frozen'"},
      returning: true
    )
  end

  # A critical failure of an Event frozen for order makes it one frozen
  # after a critical failure, whose next retry waits the first delay, as
  # any critical failure's does, rather than the "at once" of the freeze
  # for order; a replay in flight (no next retry) sets it at its outcome.
  # An Event frozen after a critical failure already keeps its schedule.
  defp found(@critical_failure, now) do
    first_retry_at = first_retry_at(@critical_failure, now)

    from frozen in FrozenEventRow,
      update: [
        set: [
          updated_at: ^now,
          cause: ^@critical_failure,
          critical_failure_at:
            fragment(
              "COALESCE(?, ?)",
              frozen.critical_failure_at,
              type(^now, :utc_datetime_usec)
            ),
          next_retry_at:
            fragment(
              "CASE WHEN ? = ? AND ? IS NOT NULL THEN ? ELSE ? END",
              frozen.cause,
              ^@out_of_order,
              frozen.next_retry_at,
              type(^first_retry_at, :utc_datetime_usec),
              frozen.next_retry_at
            )
        ]
      ]
  end

  defp found(@out_of_order, now), do: [set: [updated_at: now]]

  defp first_retry_at(@critical_failure, now),
    do: DateTime.add(now, retry_delay(0), :millisecond)

  defp first_retry_at(@out_of_order, now), do: now

  defp setting(:first_retry_delay), do: setting(:first_retry_delay, @default_first_retry_delay)
  defp setting(:max_retry_delay), do: setting(:max_retry_delay, @default_max_retry_delay)

  defp setting(:stuck_replay_timeout),
    do: setting(:stuck_replay_timeout, @default_stuck_replay_timeout)

  defp setting(:alert_after), do: setting(:alert_after, @default_alert_after)

  defp setting(:repeated_failure_log_interval),
    do: setting(:repeated_failure_log_interval, @default_repeated_failure_log_interval)

  defp setting(key, default) do
    :janus_server
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get(key, default)
  end
end
