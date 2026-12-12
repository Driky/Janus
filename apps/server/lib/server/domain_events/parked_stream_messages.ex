defmodule Server.DomainEvents.ParkedStreamMessages do
  @moduledoc """
  The parked stream messages of the outbox's durable consumers: the stream
  messages a consumer moved past without handling them, in
  `domain_events.parked_stream_messages`, one record per consumer and
  position. A record's reason says why: `"crash"`, the consumer's stream
  process crashed on it too many times in a row (see
  `Server.DomainEvents.StreamCrashes`), or `"held"`, the consumer holds it
  back because its Event is frozen (see `Server.DomainEvents.FrozenEvents`,
  which parks those with `hold/4`, and whose head alone is replayed or
  dismissed). The logic a Janus admin uses lives here, so that the
  `bin/server eval` functions of `Server.Release` and a later web screen
  share it.

  - **Park** (`park/4`, in the caller's transaction): records the stream
    message with what its outbox row says at park time (the domain event
    type, the envelope ID and the Event it is about, its payload's
    `event_id`), since the row can go once the record is closed, and the
    error and crash count that parked it. A position parked before opens
    again. A held stream message of a frozen Event stays held, in its
    frozen Event's queue, with the crashes and their error; when it is the
    head and its frozen Event has no next retry and no other held stream
    message replaying (its own replay, which the parking drops, was in
    flight), the next retry is set, as after a failed one. One held for an Event that resumed since turns
    a crash record, held for nothing. It returns the record and what is
    worth a warning about the parking (`t:notice/0`): `announce_parked/2`, once the transaction has
    committed, logs those warnings and an error, and emits
    `[:server, :domain_events, :stream_message, :parked]`.
  - **List** (`list/1`): the records still open or replaying, or every
    one, logged at info with how many.
  - **Replay** (`replay/4`): hands the stream message to its consumer
    again, out of the stream's order and moving no checkpoint (sending the
    consumer back before it would hand on every later one again): the
    record turns `"replaying"`, the consumer's stream claims it once
    (`claim_replays/2`) and sends it as `event: replay`, giving back what it
    claimed and could not write (`give_back_replays/3`), and the consumer
    reports the outcome (`report_replay/4`), echoing the replay's number:
    `"replayed"`, closed, or `"open"` again with the error. Only the
    replay asked for last takes an outcome: an earlier one's is refused
    (`:stale_replay`), so it never settles a newer one. A replay of a row the stream never
    sends is refused (`:not_a_domain_event`). Asked for again while the
    replay sent before has no outcome, it warns that the consumer may
    handle the stream message twice. Parking a record replaying again drops
    its pending replay, with a warning; parking a record again keeps who
    asked for its last replay otherwise, and its last dismissal.
  - **Dismiss** (`dismiss/4`): closes the record as `"dismissed"`, with the
    Janus admin's name and reason. Nothing is deleted: the record stays for
    the audit trail, and the outbox row goes by normal retention.

  Every action of a Janus admin is logged with their name, and so is every
  refusal, which comes back as `{:error, refusal}` (`t:refusal/0`).
  Retention (`Server.DomainEvents.Retention`) keeps the outbox rows from
  the lowest open or replaying record on, and the fold
  (`Server.DomainEvents.adopt_restored_rows/0`) moves the records'
  positions with their rows.
  """

  import Ecto.Query

  require Logger

  alias Server.DomainEvents.{
    Announcer,
    ClaimedReplay,
    FrozenEventRow,
    FrozenEvents,
    OutboxRow,
    ParkedStreamMessageRow,
    Position,
    StoredEvent
  }

  alias Server.Repo

  @typedoc """
  Why a Janus admin's action on a parked stream message was refused:
  `:not_parked`, no parked stream message of that consumer at that
  position; `{:closed, status}`, one already closed, `"replayed"` or
  `"dismissed"`; `:no_janus_admin` and `:no_reason`, an action without the
  Janus admin's name, or a dismissal without a reason; `:outbox_row_gone`,
  a replay of a stream message whose outbox row is gone;
  `:not_a_domain_event`, a replay of a stream message whose outbox row is
  no domain event the stream sends (an internal row, at the position of a
  message with an `id` and no data); `{:not_head, head}`, a held stream message
  waiting behind the head of its frozen Event, at the position `head`:
  only the head is replayed or dismissed; `{:not_ready, awaited_version}`,
  a replay of the head of a frozen Event while an outbox row of its Event
  with the lower Event version `awaited_version` lies past the consumer's
  checkpoint: a replay then would hand the head on before that version,
  so the head is replayed only once the consumer reached it, and may be
  dismissed meanwhile; `:changed`, a consumer held the
  stream message back for a frozen Event each time the action read it.
  """
  @type refusal ::
          {:not_head, Position.t()}
          | {:not_ready, pos_integer()}
          | :not_parked
          | {:closed, String.t()}
          | :no_janus_admin
          | :no_reason
          | :outbox_row_gone
          | :not_a_domain_event
          | :changed

  @typedoc "How a consumer's replay went: handled, or failed with an error."
  @type replay_outcome :: :handled | {:failed, String.t()}

  @typedoc """
  What `park/4` found worth a warning, which `announce_parked/2` logs once
  the parking committed: `:no_outbox_row`, the outbox holds no row at the
  position, so the record has no type, envelope ID or Event;
  `{:dropped_replay, janus_admin, sent_at}`, the record was replaying,
  and parking it again dropped the replay that Janus admin asked for,
  which its consumer's stream sent at `sent_at`, or `nil` when not yet.
  """
  @type notice :: :no_outbox_row | {:dropped_replay, String.t(), DateTime.t() | nil}

  @closed ["replayed", "dismissed"]

  # How many times an action starts over when the parked record it locked
  # turned held for a frozen Event it did not lock first.
  @attempts 3

  # Emitted once per stream message parked; ServerWeb.Telemetry counts it,
  # and it is the one to alert on.
  @parked_event [:server, :domain_events, :stream_message, :parked]

  @doc """
  Parks the stream message at `position` for `consumer`, with the `error`
  and the number of `crashes` that parked it. It runs in the caller's
  transaction and logs nothing: it returns the record and the notices to
  hand to `announce_parked/2` once the transaction committed. It rolls the
  transaction back with `:changed` when the record turned held for a
  frozen Event after `Server.DomainEvents.FrozenEvents.lock_of_held/2`
  found it held for none: the caller starts over, locking that frozen
  record first.
  """
  @spec park(String.t(), Position.t(), String.t(), pos_integer()) ::
          {ParkedStreamMessageRow.t(), [notice()]}
  def park(consumer, %Position{} = position, error, crashes) do
    now = DateTime.utc_now()
    # A crash on a stream message held back already (the consumer crashed
    # as it held it, or on its replay) touches its frozen Event, which is
    # locked first, as every write touching one does. The record stays
    # held, in its frozen Event's queue, with the crashes and their error,
    # while that Event is frozen (held_or_crash/1).
    frozen = FrozenEvents.lock_of_held(consumer, position)
    {copied, outbox_notices} = copy_outbox_row(position)
    parked_before = lock_parked(consumer, position)
    if changed?(parked_before, frozen), do: Repo.rollback(:changed)
    notices = outbox_notices ++ dropped_replay(parked_before)

    row = %ParkedStreamMessageRow{
      consumer: consumer,
      transaction_id: position.transaction_id,
      sequence: position.sequence,
      type: copied.type,
      envelope_id: copied.envelope_id,
      event_id: copied.event_id,
      event_version: copied.event_version,
      error: error,
      crashes: crashes,
      parked_at: now,
      status: "open",
      updated_at: now
    }

    parked =
      Repo.insert!(row,
        on_conflict: [set: held_or_crash(frozen) ++ reopened(row, copied, parked_before)],
        conflict_target: [:consumer, :transaction_id, :sequence],
        returning: true
      )

    :ok = FrozenEvents.after_crash_parked(frozen, parked, now)
    {parked, notices}
  end

  @doc """
  Parks the stream message at `position` of `consumer` as a held stream message of
  the frozen Event `frozen_event_id` (see `Server.DomainEvents.FrozenEvents`),
  with `error`, the critical handler's failure for the one that froze the
  Event, or nil for one held back behind it. It runs in the caller's
  transaction, which has locked the frozen record, and logs nothing: it
  returns the record and the notices to hand to `announce_notices/2` once
  the transaction committed.

  A position held for that frozen Event already stays as it is: two bots
  of a deploy hold the same stream message. One parked otherwise (after
  crashes, or held for an Event frozen before and resumed since) opens
  again as held for this one, as `park/4` opens a record again.
  """
  @spec hold(String.t(), Position.t(), pos_integer(), String.t() | nil) ::
          {ParkedStreamMessageRow.t(), [notice()]}
  def hold(consumer, %Position{} = position, frozen_event_id, error) do
    case lock_parked(consumer, position) do
      %ParkedStreamMessageRow{reason: "held", frozen_event_id: ^frozen_event_id} = held ->
        {held, []}

      parked_before ->
        now = DateTime.utc_now()
        {copied, outbox_notices} = copy_outbox_row(position)

        row = %ParkedStreamMessageRow{
          consumer: consumer,
          transaction_id: position.transaction_id,
          sequence: position.sequence,
          type: copied.type,
          envelope_id: copied.envelope_id,
          event_id: copied.event_id,
          event_version: copied.event_version,
          reason: "held",
          frozen_event_id: frozen_event_id,
          error: error,
          crashes: nil,
          parked_at: now,
          status: "open",
          updated_at: now
        }

        held =
          Repo.insert!(row,
            on_conflict: [
              set:
                [reason: "held", frozen_event_id: frozen_event_id] ++
                  reopened(row, copied, parked_before)
            ],
            conflict_target: [:consumer, :transaction_id, :sequence],
            returning: true
          )

        {held, outbox_notices ++ dropped_replay(parked_before)}
    end
  end

  @doc """
  Logs a warning for each of the `notices` `hold/4` returned about `held`.
  Call it once the transaction that held it has committed.
  """
  @spec announce_notices(ParkedStreamMessageRow.t(), [notice()]) :: :ok
  def announce_notices(%ParkedStreamMessageRow{} = held, notices) do
    token = Position.to_string(Position.of(held))
    Enum.each(notices, &warn_notice(&1, held, token))
  end

  @doc """
  Says that `parked` was parked: logs a warning for each of `park/4`'s
  `notices`, an error naming it, its last error and the functions with
  which a Janus admin lists, replays and dismisses it, and emits the
  telemetry event `[:server, :domain_events, :stream_message, :parked]`.
  Call it once the transaction that parked it has committed.
  """
  @spec announce_parked(ParkedStreamMessageRow.t(), [notice()]) :: :ok
  def announce_parked(%ParkedStreamMessageRow{} = parked, notices) do
    consumer = parked.consumer
    token = Position.to_string(Position.of(parked))
    Enum.each(notices, &warn_notice(&1, parked, token))

    Logger.error(
      "parked the stream message at position #{token} of consumer #{consumer} after " <>
        "#{parked.crashes} crashes in a row: #{describe(parked)}. The consumer moves past " <>
        "it. Last error: #{parked.error}. List the parked stream messages with " <>
        "bin/server eval " <>
        ~s|'Server.Release.parked_stream_messages("#{consumer}")', replay this one with | <>
        ~s|bin/server eval 'Server.Release.replay_parked_stream_message("#{consumer}", | <>
        ~s|"#{token}", "<Janus admin>")' or dismiss it with bin/server eval | <>
        ~s|'Server.Release.dismiss_parked_stream_message("#{consumer}", "#{token}", | <>
        ~s|"<Janus admin>", "<reason>")'|
    )

    :telemetry.execute(@parked_event, %{count: 1, crashes: parked.crashes}, %{
      consumer: parked.consumer,
      position: Position.to_string(Position.of(parked)),
      type: parked.type,
      envelope_id: parked.envelope_id,
      event_id: parked.event_id
    })
  end

  @doc """
  What a parked stream message is, in words: its domain event type, its
  envelope ID and the Event it is about, each said to be unknown or none
  when the record has none.
  """
  @spec describe(ParkedStreamMessageRow.t()) :: String.t()
  def describe(%ParkedStreamMessageRow{} = parked) do
    type = parked.type || "an unknown domain event type"

    envelope =
      if parked.envelope_id, do: "envelope ID #{parked.envelope_id}", else: "no envelope ID"

    event = if parked.event_id, do: "about Event #{parked.event_id}", else: "about no Event"
    "#{type}, #{envelope}, #{event}"
  end

  # A record held for a frozen Event that is frozen still stays held for
  # it. One held for a frozen Event that resumed since (a consumer read it
  # again once its checkpoint was cleared, or a restore brought an older
  # one back) is held for nothing any more: it is parked as any crash is,
  # for a Janus admin to replay or dismiss.
  defp held_or_crash(%FrozenEventRow{}), do: []
  defp held_or_crash(nil = _frozen), do: [reason: "crash", frozen_event_id: nil]

  # A position parked before (a restore brought the consumer's checkpoint
  # back before it, or it crashed again once dismissed) keeps its one
  # record, which opens again with the new crash; its history of replays
  # (their count and the last one's error) stays, and so does the last
  # dismissal (who dismissed it and why), for the audit trail: status
  # "open" already says it no longer holds, and whoever looks at the record
  # again sees it was analyzed once. A replay still pending is dropped
  # (pending_replay_cleared/1):
  # no stream sends an open record's replay, and no outcome is expected for
  # it. What the outbox row said is kept, should the row be gone now.
  defp reopened(row, copied, parked_before) do
    still_known = for {field, value} <- copied, value != nil, do: {field, value}

    [
      status: "open",
      error: row.error,
      crashes: row.crashes,
      parked_at: row.parked_at,
      closed_at: nil,
      updated_at: row.updated_at
    ] ++ pending_replay_cleared(parked_before) ++ still_known
  end

  # Only a record replaying has a replay pending; any other keeps who asked
  # for its last replay and when, for the audit trail.
  defp pending_replay_cleared(%ParkedStreamMessageRow{status: "replaying"}),
    do: [replay_requested_at: nil, replay_requested_by: nil, replay_sent_at: nil]

  defp pending_replay_cleared(_not_replaying), do: []

  # Record, don't reconstruct: the outbox row can go once the record is
  # closed, so what it said is copied now. The consumer's checkpoint holds
  # retention back from the row it handles, so a missing row means a
  # consumer reported a position it was never sent, or read without a
  # checkpoint while retention deleted the row: it is parked all the same,
  # since the consumer must move past it, and the log says what is missing.
  defp copy_outbox_row(position) do
    case Repo.one(outbox_row(position)) do
      %OutboxRow{} = row ->
        {%{
           type: row.type,
           envelope_id: row.event_id,
           event_id: StoredEvent.about_event(row.payload),
           event_version: row.event_version
         }, []}

      nil ->
        {%{type: nil, envelope_id: nil, event_id: nil, event_version: nil}, [:no_outbox_row]}
    end
  end

  # The record parked at the position before, if any, locked, so a replay
  # asked for meanwhile waits for this parking.
  defp lock_parked(consumer, position),
    do: Repo.one(at(consumer, position) |> lock("FOR UPDATE"))

  # A record replaying loses its pending replay as it opens again: the
  # Janus admin who asked for it must ask again.
  defp dropped_replay(%ParkedStreamMessageRow{status: "replaying"} = replaying),
    do: [{:dropped_replay, replaying.replay_requested_by, replaying.replay_sent_at}]

  defp dropped_replay(_not_replaying), do: []

  defp warn_notice({:dropped_replay, janus_admin, nil = _sent_at}, parked, token) do
    Logger.warning(
      "parked the stream message at position #{token} of consumer #{parked.consumer} again " <>
        "while it was replaying: the replay Janus admin #{janus_admin} asked for is dropped, " <>
        "so ask for it again once the cause is fixed"
    )
  end

  # Sent, the replay is the consumer's: it may still handle it, and its
  # outcome then finds the record open, which refuses it.
  defp warn_notice({:dropped_replay, janus_admin, sent_at}, parked, token) do
    Logger.warning(
      "parked the stream message at position #{token} of consumer #{parked.consumer} again " <>
        "while it was replaying: the replay Janus admin #{janus_admin} asked for was sent at " <>
        "#{DateTime.to_iso8601(sent_at)} and has no outcome yet, so the consumer may still " <>
        "handle it, and its outcome will be refused. Ask for it again once the cause is " <>
        "fixed, knowing the consumer may then handle it twice"
    )
  end

  defp warn_notice(:no_outbox_row, parked, token) do
    Logger.warning(
      "parked the stream message at position #{token} for consumer #{parked.consumer}, but " <>
        "the outbox holds no row there: its domain event type, envelope ID and Event are " <>
        "unknown"
    )
  end

  defp outbox_row(position) do
    from row in OutboxRow,
      where: row.transaction_id == ^position.transaction_id and row.sequence == ^position.sequence
  end

  @doc """
  Asks for a replay of the parked stream message of `consumer` at
  `position`, for the Janus admin `janus_admin`: marks its record
  `"replaying"`, with who asked and when, and counts the replay. The
  consumer's stream (`ServerWeb.DomainEventStream`) then sends it once, out
  of the stream's order and without moving any checkpoint, and the
  consumer reports its outcome (`report_replay/4`). Of a frozen Event,
  only the head is replayed (`{:not_head, head}` otherwise), and only once
  it is ready: while an outbox row of its Event with a lower Event version
  lies past the consumer's checkpoint, the replay is refused
  (`{:not_ready, awaited_version}`), since it would hand the head on
  before that version; the retry job replays it once the consumer reached
  it, and a dismissal is allowed meanwhile.

  Once the request has committed, it wakes the readers of the outbox, as
  a command that recorded domain events does, so the consumer's stream
  sends it at once rather than at its next poll.

  Options:

    * `:pubsub`: the `Phoenix.PubSub` to wake the readers on, as in
      `Server.DomainEvents.transact/2`. Defaults to `Server.PubSub`.
    * `:wake`: `false` wakes no reader, for a caller whose PubSub reaches
      no running server, such as `bin/server eval`, which runs in a VM of
      its own: the stream then sends the replay at its next poll.
      Defaults to `true`.
  """
  @spec replay(String.t(), Position.t(), String.t(), keyword()) ::
          {:ok, ParkedStreamMessageRow.t()} | {:error, refusal()}
  def replay(consumer, %Position{} = position, janus_admin, options \\ []) do
    with :ok <- require_text(janus_admin, :no_janus_admin),
         {:ok, replaying} <-
           transact_unchanged(fn -> request_replay(consumer, position, janus_admin) end) do
      Logger.info(
        "Janus admin #{janus_admin} asked for replay #{replaying.replays} of the parked " <>
          "stream message at position #{Position.to_string(position)} of consumer #{consumer}"
      )

      :ok = warn_unanswered(replaying, janus_admin)
      if Keyword.get(options, :wake, true), do: :ok = wake(Keyword.take(options, [:pubsub]))
      {:ok, replaying}
    end
    |> log_refusal("replay", janus_admin, consumer, position)
  end

  # Asking again is allowed, for a replay that got no outcome; but while
  # the consumer may still be handling the one sent, it may handle the
  # stream message twice.
  defp warn_unanswered(%ParkedStreamMessageRow{unanswered_replay_sent_at: nil}, _janus_admin),
    do: :ok

  defp warn_unanswered(%ParkedStreamMessageRow{} = replaying, janus_admin) do
    sent_at = DateTime.to_iso8601(replaying.unanswered_replay_sent_at)
    token = Position.to_string(Position.of(replaying))

    Logger.warning(
      "Janus admin #{janus_admin} asked again for the replay of the parked stream message " <>
        "at position #{token} of consumer #{replaying.consumer}, whose previous replay was " <>
        "sent at #{sent_at} and has no outcome yet: the consumer may handle the stream " <>
        "message twice"
    )
  end

  defp request_replay(consumer, position, janus_admin) do
    now = DateTime.utc_now()

    with {:ok, frozen} <- FrozenEvents.require_ready_head(consumer, position) do
      request_parked_replay(consumer, position, janus_admin, now, frozen)
    end
  end

  defp request_parked_replay(consumer, position, janus_admin, now, frozen) do
    case Repo.one(at(consumer, position) |> lock("FOR UPDATE")) do
      nil ->
        {:error, :not_parked}

      parked when frozen == nil and parked.reason == "held" and parked.status not in @closed ->
        {:error, :changed}

      %ParkedStreamMessageRow{status: status} when status in @closed ->
        {:error, {:closed, status}}

      %ParkedStreamMessageRow{} = parked ->
        with :ok <- replayable(position), do: mark_replaying(parked, janus_admin, now)
    end
  end

  @doc """
  Asks for a replay of the held stream message `parked`, open or replaying, for
  `requested_by`, a marker such as
  `Server.DomainEvents.FrozenEvents.automatic_retry/0`, in the caller's
  transaction, which has locked its frozen record: marks it `"replaying"`,
  as `replay/4` does, only while it is still as `parked` has it (same
  status, same count of replays), and returns it, or `{:error, refusal}`
  when its outbox row is gone or no domain event the stream sends, or
  `{:error, :changed}` when it changed since it was read. It logs nothing
  and wakes no stream: the caller does, once its transaction committed.
  """
  @spec request_held_replay(ParkedStreamMessageRow.t(), String.t(), DateTime.t()) ::
          {:ok, ParkedStreamMessageRow.t()} | {:error, refusal() | :changed}
  def request_held_replay(%ParkedStreamMessageRow{} = parked, requested_by, now) do
    position = Position.of(parked)

    with :ok <- replayable(position) do
      still_open =
        where(
          at(parked.consumer, position),
          [unchanged],
          unchanged.status == ^parked.status and unchanged.replays == ^parked.replays
        )
        |> select([unchanged], unchanged)

      case Repo.update_all(still_open,
             set: [
               status: "replaying",
               replay_requested_at: now,
               replay_requested_by: requested_by,
               replay_sent_at: nil,
               updated_at: now
             ],
             inc: [replays: 1]
           ) do
        {1, [replaying]} -> {:ok, replaying}
        {0, []} -> {:error, :changed}
      end
    end
  end

  @doc """
  Opens the held stream message `parked` again, in the caller's
  transaction, which has locked its frozen record, when its replay cannot
  be asked for (`request_held_replay/3` refused it): `"open"`, with `why`
  as its `last_replay_error`, as a failed replay leaves it, only while it
  is still as `parked` has it (same status, same count of replays). Returns
  it as it is now. It logs nothing: the caller does, once its transaction
  committed.
  """
  @spec reopen_unreplayable(ParkedStreamMessageRow.t(), String.t(), DateTime.t()) ::
          ParkedStreamMessageRow.t()
  def reopen_unreplayable(%ParkedStreamMessageRow{} = parked, why, now) do
    position = Position.of(parked)

    still_as_read =
      where(
        at(parked.consumer, position),
        [unchanged],
        unchanged.status == ^parked.status and unchanged.replays == ^parked.replays
      )
      |> select([unchanged], unchanged)

    case Repo.update_all(still_as_read,
           set: [status: "open", last_replay_error: why, updated_at: now]
         ) do
      {1, [reopened]} -> reopened
      {0, []} -> Repo.one!(at(parked.consumer, position))
    end
  end

  @doc """
  Wakes the readers of the outbox once replays were asked for, so the
  consumers' streams send them at once rather than at their next poll.
  Best effort: a lost wake-up is logged, and only delays them. Takes
  `:pubsub` as `replay/4` does.
  """
  @spec wake_streams(keyword()) :: :ok
  def wake_streams(options \\ []), do: wake(Keyword.take(options, [:pubsub]))

  # There must be an outbox row to hand on, and one the stream sends.
  defp replayable(position) do
    case Repo.one(select(outbox_row(position), [row], row.type)) do
      nil -> {:error, :outbox_row_gone}
      type -> if sent?(type), do: :ok, else: {:error, :not_a_domain_event}
    end
  end

  # Whether the stream sends outbox rows of type, those with a DomainEvent
  # variant: the module configured as :stream_types lists them with its
  # types/0 (see config/config.exs). Read at compile time, so a missing key
  # fails the build rather than a Janus admin's replay. It holds a module
  # name only, so it adds no compile-time dependency on that module, and
  # it is called through stream_types/0, at runtime, so the boundary of the
  # domain events platform keeps its one dependency on ServerWeb in config.
  @stream_types Application.compile_env!(:janus_server, [__MODULE__, :stream_types])

  defp sent?(type), do: type in stream_types().types()

  defp stream_types, do: @stream_types

  # A record replaying whose replay was sent got no outcome yet: the
  # consumer may still be handling it, so the result says when it was sent.
  defp mark_replaying(parked, janus_admin, now) do
    unanswered_since = if parked.status == "replaying", do: parked.replay_sent_at

    parked
    |> Ecto.Changeset.change(
      status: "replaying",
      replay_requested_at: now,
      replay_requested_by: janus_admin,
      replay_sent_at: nil,
      replays: parked.replays + 1,
      updated_at: now
    )
    |> Repo.update()
    |> case do
      {:ok, replaying} -> {:ok, %{replaying | unanswered_replay_sent_at: unanswered_since}}
      {:error, _changeset} = failed -> failed
    end
  end

  # One statement claims every replay asked for and not sent yet, so two
  # streams of one consumer (the old and the new bot of a deploy) never
  # both send one: the second waits for the first's row lock, then finds
  # it sent. A claimed record whose outbox row is gone (deleted by hand)
  # comes back without one.
  @claim_replays """
  WITH claimed AS (
    UPDATE domain_events.parked_stream_messages SET replay_sent_at = $2, updated_at = $2
    WHERE consumer = $1 AND status = 'replaying' AND replay_sent_at IS NULL
    RETURNING transaction_id, sequence, replays
  )
  SELECT claimed.transaction_id, claimed.sequence, claimed.replays, outbox.event_id,
    outbox.event_version, outbox.type, outbox.occurred_at, outbox.payload
  FROM claimed LEFT JOIN domain_events.outbox
    ON (outbox.transaction_id, outbox.sequence) = (claimed.transaction_id, claimed.sequence)
  ORDER BY claimed.transaction_id, claimed.sequence
  """

  @doc """
  Claims the replays asked for `consumer` and not sent yet, marking them
  sent at `claimed_at`, and returns them, in position order, each with its
  outbox row and its replay number, for the consumer's stream to send, each
  once. A replay whose outbox row
  is gone is claimed all the same, with a warning, and not returned: it
  stays `"replaying"`, and a Janus admin dismisses it. The stream gives
  back what it could not write with `give_back_replays/3`.
  """
  @spec claim_replays(String.t(), DateTime.t()) :: [ClaimedReplay.t()]
  def claim_replays(consumer, claimed_at \\ DateTime.utc_now()) when is_binary(consumer) do
    %{rows: rows} = Repo.query!(@claim_replays, [consumer, claimed_at])

    for [transaction_id, sequence, replay, event_id, event_version, type, occurred_at, payload] <-
          rows,
        stored =
          stored_event(
            consumer,
            %Position{transaction_id: transaction_id, sequence: sequence},
            event_id,
            event_version,
            type,
            occurred_at,
            payload
          ),
        stored != nil,
        do: %ClaimedReplay{event: stored, replay: replay}
  end

  @doc """
  Gives back the replays of `consumer` at the positions of `unsent`, which
  it claimed at `claimed_at` and could not hand on: the bot's stream when
  its client went before it wrote them. They turn unsent again, so the
  consumer's next stream hands them on. A record asked for
  again since, or no longer replaying, is left as it is. Logged at info,
  with the positions given back.
  """
  @spec give_back_replays(String.t(), [ClaimedReplay.t()], DateTime.t()) :: :ok
  def give_back_replays(_consumer, [], _claimed_at), do: :ok

  def give_back_replays(consumer, unsent, claimed_at) do
    now = DateTime.utc_now()

    given_back =
      for %ClaimedReplay{event: event} <- unsent,
          position = Position.of(event),
          give_back(consumer, position, claimed_at, now) == 1,
          do: Position.to_string(position)

    if given_back != [] do
      Logger.info(
        "consumer #{consumer} claimed the replays at positions " <>
          "#{Enum.join(given_back, ", ")} and could not hand them on: they are given back, " <>
          "and handed on again the next time the consumer reads"
      )
    end

    :ok
  end

  @doc """
  Opens again the record of `consumer` whose replay of `event` its stream
  claimed at `claimed_at` and will not send, its outbox row being no
  domain event the stream sends (`replay/4` refuses those, so this takes a
  replay asked for before it did): `"open"`, with why as its
  `last_replay_error`, and a warning, for a Janus admin to dismiss it.
  """
  @spec reopen_unsendable_replay(String.t(), ClaimedReplay.t(), DateTime.t()) :: :ok
  def reopen_unsendable_replay(consumer, %ClaimedReplay{event: event}, claimed_at) do
    position = Position.of(event)
    why = why_refused(:not_a_domain_event)

    still_claimed =
      where(
        at(consumer, position),
        [parked],
        parked.status == "replaying" and parked.replay_sent_at == ^claimed_at
      )

    {reopened, _rows} =
      Repo.update_all(still_claimed,
        set: [status: "open", last_replay_error: why, updated_at: DateTime.utc_now()]
      )

    Logger.warning(
      "sent no replay of the parked stream message at position #{Position.to_string(position)} " <>
        "of consumer #{consumer}, of type #{event.type}: #{why}. " <> reopened_text(reopened)
    )
  end

  defp reopened_text(1 = _reopened), do: "It is open again: dismiss it"

  # A Janus admin asked again, or the consumer parked it again, between
  # the claim and now: the record is no longer this claim's to open.
  defp reopened_text(0 = _reopened) do
    "It is not opened again: it was asked for again or parked again since that stream " <>
      "claimed it, so it is left as it is"
  end

  # Only the claim this stream made: a record asked for again since has
  # another, or none yet.
  defp give_back(consumer, position, claimed_at, now) do
    still_claimed =
      where(
        at(consumer, position),
        [parked],
        parked.status == "replaying" and parked.replay_sent_at == ^claimed_at
      )

    {given_back, _rows} =
      Repo.update_all(still_claimed, set: [replay_sent_at: nil, updated_at: now])

    given_back
  end

  defp stored_event(consumer, position, nil = _event_id, _version, _type, _at, _payload) do
    Logger.warning(
      "claimed the replay of the parked stream message at position " <>
        "#{Position.to_string(position)} of consumer #{consumer}, but its outbox row is gone: " <>
        "nothing is sent, so dismiss it"
    )

    nil
  end

  defp stored_event(_consumer, position, event_id, event_version, type, occurred_at, payload) do
    %StoredEvent{
      transaction_id: position.transaction_id,
      sequence: position.sequence,
      event_id: Ecto.UUID.cast!(event_id),
      event_version: event_version,
      type: type,
      occurred_at: occurred_at,
      payload: payload
    }
  end

  @doc """
  Records the outcome of replay number `replay` (as the stream sent it,
  see `claim_replays/2`) the consumer handled: `:handled` closes the
  record as `"replayed"` (a failure of a handler that is not critical
  inside the consumer's dispatcher is still a handled replay, as for the
  stream); `{:failed, error}` puts it back `"open"`, with the error, for a
  Janus admin to replay again or dismiss. The outcome of a held stream message
  goes on, in the same transaction, to its frozen Event
  (`Server.DomainEvents.FrozenEvents.after_outcome/4`): the next held
  record's replay, the resume, or the next retry.

  Only the record `"replaying"` that replay takes an outcome: the outcome
  of an earlier replay, which a Janus admin asked for again since, is
  `{:error, :stale_replay}`, and changes nothing, so it never settles the
  newer one; any other is `{:error, :not_replaying}`, as is a position
  with no parked stream message. Options: `:pubsub`, as `replay/4` takes
  it, to wake the streams for what follows, and `:now`, the instant of the
  outcome, from which the next retry and the alert's clock count (the
  current instant by default).
  """
  @spec report_replay(String.t(), Position.t(), pos_integer(), replay_outcome(), keyword()) ::
          :ok | {:error, :stale_replay | :not_replaying}
  def report_replay(consumer, %Position{} = position, replay, outcome, options \\ []) do
    now = Keyword.get_lazy(options, :now, &DateTime.utc_now/0)

    case transact_unchanged(fn -> settle_replay(consumer, position, replay, outcome, now) end) do
      {:ok, followup} ->
        :ok = log_outcome(consumer, position, outcome)
        FrozenEvents.announce_followup(followup, options)

      {:error, :unsettled} ->
        unsettled(consumer, position, replay)

      {:error, :changed} ->
        raise "the parked stream message at position #{Position.to_string(position)} of " <>
                "consumer #{consumer} turned held for a frozen Event each time its outcome " <>
                "was settled: report it again"
    end
  end

  # A held stream message's frozen Event is locked first, as every write that
  # touches a frozen Event locks it, then the record takes the outcome, and
  # the frozen Event follows it in the same transaction.
  defp settle_replay(consumer, position, replay, outcome, now) do
    frozen = FrozenEvents.lock_of_held(consumer, position)

    if changed?(lock_parked(consumer, position), frozen),
      do: {:error, :changed},
      else: settle_locked(consumer, position, replay, outcome, now, frozen)
  end

  defp settle_locked(consumer, position, replay, outcome, now, frozen) do
    replaying =
      where(
        at(consumer, position),
        [parked],
        parked.status == "replaying" and parked.replays == ^replay
      )

    case Repo.update_all(select(replaying, [parked], parked),
           set: [updated_at: now] ++ outcome_fields(outcome, now)
         ) do
      {1, [settled]} -> {:ok, FrozenEvents.after_outcome(frozen, settled, outcome, now)}
      {0, []} -> {:error, :unsettled}
    end
  end

  # Why no record took the outcome: a newer replay replaying there, which
  # is routine once a Janus admin asked again (logged at info), or none.
  defp unsettled(consumer, position, replay) do
    newer =
      where(
        at(consumer, position),
        [parked],
        parked.status == "replaying" and parked.replays > ^replay
      )

    case Repo.one(select(newer, [parked], parked.replays)) do
      nil ->
        {:error, :not_replaying}

      newer_replay ->
        Logger.info(
          "refused the outcome of replay #{replay} of the parked stream message at position " <>
            "#{Position.to_string(position)} of consumer #{consumer}: a Janus admin asked for " <>
            "replay #{newer_replay} since, which is still replaying, so nothing changed"
        )

        {:error, :stale_replay}
    end
  end

  defp log_outcome(consumer, position, {:failed, error}) do
    Logger.warning(
      "consumer #{consumer} failed the replay of the parked stream message at position " <>
        "#{Position.to_string(position)}: #{error}. It is open again: replay it again or " <>
        "dismiss it"
    )
  end

  defp log_outcome(consumer, position, :handled) do
    Logger.info(
      "consumer #{consumer} handled the replay of the parked stream message at position " <>
        "#{Position.to_string(position)}, which is closed as replayed"
    )
  end

  defp outcome_fields(:handled, now), do: [status: "replayed", closed_at: now]
  defp outcome_fields({:failed, error}, _now), do: [status: "open", last_replay_error: error]

  @doc """
  Dismisses the parked stream message of `consumer` at `position`: closes
  its record as `"dismissed"`, with the name of the Janus admin who
  dismissed it and their `reason`. Nothing is deleted: the record stays
  for the audit trail, the consumer never gets that stream message again,
  and the outbox row goes later by normal retention, once nothing open
  holds it back.

  Dismissing the head of a frozen Event goes on with its resume in the
  same transaction, as a handled replay of it would (see
  `Server.DomainEvents.FrozenEvents`); a held stream message behind the head is
  refused (`{:not_head, head}`). Options: `:pubsub` and `:wake`, as
  `replay/4` takes them, for the replay the resume asks for.
  """
  @spec dismiss(String.t(), Position.t(), String.t(), String.t(), keyword()) ::
          {:ok, ParkedStreamMessageRow.t()} | {:error, refusal()}
  def dismiss(consumer, %Position{} = position, janus_admin, reason, options \\ []) do
    with :ok <- require_text(janus_admin, :no_janus_admin),
         :ok <- require_text(reason, :no_reason),
         {:ok, {dismissed, followup}} <-
           transact_unchanged(fn -> close_dismissed(consumer, position, janus_admin, reason) end) do
      Logger.info(
        "Janus admin #{janus_admin} dismissed the parked stream message at position " <>
          "#{Position.to_string(position)} of consumer #{consumer}: #{reason}"
      )

      :ok = FrozenEvents.announce_followup(followup, options)
      {:ok, dismissed}
    end
    |> log_refusal("dismissal", janus_admin, consumer, position)
  end

  # Best effort, after the commit: the stream also polls, so a lost wake-up
  # only delays the replay, and is logged.
  defp wake(feed_options) do
    case Announcer.announce(feed_options) do
      :ok -> :ok
      {:error, reason} -> warn_wake_failure(inspect(reason))
    end
  catch
    kind, reason -> warn_wake_failure(Exception.format_banner(kind, reason))
  end

  defp warn_wake_failure(reason) do
    Logger.warning(
      "could not wake the domain event streams after a replay was asked for: #{reason}. " <>
        "The consumer's stream sends it at its next poll."
    )
  end

  # Every refused action of a Janus admin is logged, as their actions are.
  defp log_refusal({:error, refusal} = refused, action, janus_admin, consumer, position) do
    Logger.warning(
      "refused Janus admin #{janus_admin}'s #{action} of the stream message at position " <>
        "#{Position.to_string(position)} of consumer #{consumer}: #{why_refused(refusal)}"
    )

    refused
  end

  defp log_refusal(done, _action, _janus_admin, _consumer, _position), do: done

  @doc "Why a Janus admin's action was refused, in words."
  @spec why_refused(refusal()) :: String.t()
  def why_refused(:not_parked), do: "no stream message of that consumer is parked there"
  def why_refused({:closed, status}), do: "it is closed already, #{status}"
  def why_refused(:no_janus_admin), do: "no Janus admin's name was given"
  def why_refused(:no_reason), do: "no reason was given"

  def why_refused({:not_head, head}) do
    "it is held back behind the head of its frozen Event, the stream message at position " <>
      "#{Position.to_string(head)}: only the head is replayed or dismissed, so replay or " <>
      "dismiss that one first"
  end

  def why_refused({:not_ready, awaited_version}) do
    "its Event waits for its Event version #{awaited_version}, which lies past the consumer's " <>
      "checkpoint: a replay now would hand this stream message on before that lower version, " <>
      "so let the consumer reach it, after which the server replays the head itself, or " <>
      "dismiss the head"
  end

  def why_refused(:outbox_row_gone), do: "its outbox row is gone, so there is nothing to hand on"

  def why_refused(:changed) do
    "a consumer held it back for a frozen Event each time the action read it, so try again"
  end

  def why_refused(:not_a_domain_event),
    do: "its outbox row is no domain event the stream sends, so there is nothing to hand on"

  defp close_dismissed(consumer, position, janus_admin, reason) do
    now = DateTime.utc_now()

    with {:ok, frozen} <- FrozenEvents.require_head(consumer, position),
         {:ok, dismissed} <-
           close_parked_dismissed(consumer, position, janus_admin, reason, now, frozen) do
      {:ok, {dismissed, FrozenEvents.after_closed(frozen, now)}}
    end
  end

  defp close_parked_dismissed(consumer, position, janus_admin, reason, now, frozen) do
    case Repo.one(at(consumer, position) |> lock("FOR UPDATE")) do
      %ParkedStreamMessageRow{status: status} when status in @closed ->
        {:error, {:closed, status}}

      parked when frozen == nil and parked.reason == "held" ->
        {:error, :changed}

      %ParkedStreamMessageRow{} = parked ->
        parked
        |> Ecto.Changeset.change(
          status: "dismissed",
          dismissed_by: janus_admin,
          dismissal_reason: reason,
          closed_at: now,
          updated_at: now
        )
        |> Repo.update()

      nil ->
        {:error, :not_parked}
    end
  end

  # A record found held for no frozen Event, so with none locked, that is
  # held now, open or replaying: a hold committed after
  # FrozenEvents.lock_of_held/2 read it. Its frozen record must be locked
  # first, so the action starts over.
  defp changed?(%ParkedStreamMessageRow{reason: "held", status: status}, nil = _frozen)
       when status not in @closed,
       do: true

  defp changed?(_parked, _frozen), do: false

  # Runs `fun` in a transaction, and again, up to @attempts times, while it
  # answers `{:error, :changed}`.
  defp transact_unchanged(fun, attempts_left \\ @attempts) do
    case Repo.transact(fun) do
      {:error, :changed} when attempts_left > 1 -> transact_unchanged(fun, attempts_left - 1)
      result -> result
    end
  end

  defp require_text(text, refusal) do
    if String.trim(text) == "", do: {:error, refusal}, else: :ok
  end

  defp at(consumer, position) do
    from parked in ParkedStreamMessageRow,
      where:
        parked.consumer == ^consumer and parked.transaction_id == ^position.transaction_id and
          parked.sequence == ^position.sequence
  end

  @doc """
  The parked stream messages a Janus admin still has to act on, `"open"`
  and `"replaying"` ones, in the order of their consumers and positions.

  Options:

    * `:consumer`: only that consumer's.
    * `:include_closed`: `true` lists the closed ones too, `"replayed"`
      and `"dismissed"`, for the audit trail.
  """
  @spec list(keyword()) :: [ParkedStreamMessageRow.t()]
  def list(options \\ []) do
    query =
      from parked in ParkedStreamMessageRow,
        order_by: [parked.consumer, parked.transaction_id, parked.sequence]

    query =
      case Keyword.fetch(options, :consumer) do
        {:ok, consumer} -> where(query, [parked], parked.consumer == ^consumer)
        :error -> query
      end

    query =
      if Keyword.get(options, :include_closed, false),
        do: query,
        else: where(query, [parked], parked.status not in @closed)

    listed = Repo.all(query)
    Logger.info("listed #{length(listed)} parked stream messages #{listing(options)}")
    listed
  end

  defp listing(options) do
    whose =
      case Keyword.fetch(options, :consumer) do
        {:ok, consumer} -> "of consumer #{consumer}"
        :error -> "of every consumer"
      end

    which =
      if Keyword.get(options, :include_closed, false),
        do: "open, replaying or closed",
        else: "open or replaying"

    "#{whose}, #{which}"
  end
end
