defmodule Server.Release do
  @moduledoc """
  Database tasks for the release, which has no Mix. Run them with
  `bin/server eval`, for example the migrations the image runs before it
  starts the server:

      bin/server eval "Server.Release.migrate()"

  Every function raises when the database cannot be reached, and
  `migrate/0` and `rollback/2` when a migration fails, so `bin/server eval`
  exits non-zero. The image's start command
  then stops before the server starts, the new container never turns
  healthy, and Coolify keeps the old one serving.

  The migrations run in the new container, not as Coolify's pre-deployment
  command: Coolify runs that command with `docker exec` in the container
  already serving, so it would run the previous image's migrations, or
  none on the first deploy (see "Deployment" in the server's README).

  A Janus admin lists, replays and dismisses parked stream messages with
  `parked_stream_messages/0`, `replay_parked_stream_message/3` and
  `dismiss_parked_stream_message/4`, thin wrappers that print their result
  around `Server.DomainEvents.ParkedStreamMessages`.

  Several containers starting at once would each migrate; Ecto's migration
  lock (by default, `LOCK TABLE schema_migrations` inside the migration's
  transaction) makes them take turns. The server runs one replica.
  """
  alias Server.DomainEvents

  alias Server.DomainEvents.{
    ConsumerPositions,
    FrozenEventRow,
    FrozenEvents,
    ParkedStreamMessageRow,
    ParkedStreamMessages,
    Position,
    Retention
  }

  require Logger

  @app :janus_server

  @doc """
  Runs the pending migrations of every repo in the `:ecto_repos` setting,
  then adopts the outbox rows a restore brought from another database
  (`Server.DomainEvents.adopt_restored_rows/0`), which changes nothing on
  every start but the first after such a restore.
  """
  @spec migrate() :: [[integer()]]
  def migrate do
    load_app()

    versions =
      for repo <- repos() do
        {:ok, versions, _started} =
          Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :up, all: true))

        versions
      end

    :ok = adopt_restored_rows()
    versions
  end

  @doc """
  Reverts the migrations of `repo` down to `version`, that one included.
  """
  @spec rollback(module(), integer()) :: [integer()]
  def rollback(repo, version) do
    load_app()

    {:ok, versions, _started} =
      Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :down, to: version))

    versions
  end

  @doc """
  Clears the stream checkpoint of every consumer of the outbox, so that
  each reads the stream from the start of the outbox the next time it
  starts, and returns the consumers it cleared, in name order. A retired
  consumer (`Server.DomainEvents.Retention.retired?/1`) it clears runs
  nowhere, and the log says so:

      bin/server eval "Server.Release.reset_consumer_positions()"

  Run it after restoring the database, with the bot stopped (a running bot
  would save the position it holds in memory again), and start the bot
  right after it: a consumer without a checkpoint holds nothing back from
  retention. Run it too when rolling forward again from a rollback to a
  version that read the outbox by sequence, on the new server, since no
  such version has this function. See "Backups and restore" and "Rolling
  back past the checkpoints" in the server's README.
  """
  @spec reset_consumer_positions() :: [String.t()]
  def reset_consumer_positions, do: reset_with(&ConsumerPositions.reset_all/0)

  @doc """
  Clears the stream checkpoint of `consumer` alone, and returns `[consumer]`,
  or `[]` when it had none:

      bin/server eval 'Server.Release.reset_consumer_positions("web")'

  Run it for a consumer that is gone for good: its checkpoint holds back
  the retention of the outbox (`Server.DomainEvents.Retention`), which
  never deletes a row a consumer with a checkpoint has not read. Clearing
  a retired consumer (`Server.DomainEvents.Retention.retired?/1`) is
  allowed, and the log says no server reads it any more: retention deletes
  its records at each run anyway.
  """
  @spec reset_consumer_positions(String.t()) :: [String.t()]
  def reset_consumer_positions(consumer) when is_binary(consumer),
    do: reset_with(fn -> ConsumerPositions.reset(consumer) end)

  # The first line of an error, at most this long, in a listing.
  @error_preview 200

  @doc """
  Prints the parked stream messages a Janus admin still has to act on,
  open or replaying, of every consumer, one per line, and returns them:

      bin/server eval "Server.Release.parked_stream_messages()"

  Each line names the consumer, the position (the token to give
  `replay_parked_stream_message/3` and `dismiss_parked_stream_message/4`),
  the domain event type, the envelope ID, the Event it is about, its
  status, why it was parked and when (after how many crashes, or held back
  while its Event is frozen, see `frozen_events/0`), how many replays were
  asked for, and the first line of its error. `bin/server eval`
  prints nothing of a return value, so this prints.
  """
  @spec parked_stream_messages() :: [ParkedStreamMessageRow.t()]
  def parked_stream_messages, do: print_parked([], "of every consumer")

  @doc """
  Prints the parked stream messages of `consumer` alone, as
  `parked_stream_messages/0` does:

      bin/server eval 'Server.Release.parked_stream_messages("bot")'
  """
  @spec parked_stream_messages(String.t()) :: [ParkedStreamMessageRow.t()]
  def parked_stream_messages(consumer) when is_binary(consumer),
    do: print_parked([consumer: consumer], "of consumer #{consumer}")

  @doc """
  Asks for the replay of the parked stream message of `consumer` at
  `position`, the token a listing or a log line names, for the Janus admin
  `janus_admin`, and prints what happens next, or why it was refused:

      bin/server eval 'Server.Release.replay_parked_stream_message("bot", "742-18", "ada")'

  The consumer's stream sends it once, out of the stream's order and
  without moving any checkpoint, at its next poll (this VM's wake-up
  reaches no running server), and the consumer reports how it went. A
  replay may repeat an effect the stream message had before it crashed.
  Asked for again while the replay sent before has no outcome yet, it
  prints when that one was sent: the consumer may still be handling it,
  and so handle the stream message twice. A retired consumer
  (`Server.DomainEvents.Retention.retired?/1`) is refused, since nothing
  consumes its stream messages any more. Returns what
  `Server.DomainEvents.ParkedStreamMessages.replay/4` returns,
  `{:error, :retired_consumer}` or `{:error, :unreadable_position}`.
  """
  @spec replay_parked_stream_message(String.t(), String.t(), String.t()) ::
          {:ok, ParkedStreamMessageRow.t()} | {:error, term()}
  def replay_parked_stream_message(consumer, position, janus_admin) do
    with_live_consumer_at(consumer, position, fn position ->
      fn -> ParkedStreamMessages.replay(consumer, position, janus_admin, wake: false) end
      |> with_repo()
      |> print_outcome(fn replaying ->
        "Asked for replay #{replaying.replays} of the parked stream message at position " <>
          "#{Position.to_string(position)} of consumer #{consumer}. " <>
          "The consumer's stream sends it at its next poll, within seconds, and the " <>
          "consumer reports how it went:" <>
          " list the parked stream messages to see it replayed, or open again." <>
          unanswered(replaying)
      end)
    end)
  end

  @doc """
  Dismisses the parked stream message of `consumer` at `position`, for the
  Janus admin `janus_admin`, with their `reason` (required), and prints so,
  or why it was refused:

      bin/server eval 'Server.Release.dismiss_parked_stream_message("bot", "742-18", "ada", "the roster is right already")'

  Nothing is deleted: the record stays, closed, with who dismissed it,
  when and why, the consumer never gets that stream message again, and
  its outbox row goes later by normal retention. Dismiss once the cause is
  understood and fixed. A retired consumer
  (`Server.DomainEvents.Retention.retired?/1`) is refused: nothing
  consumes its stream messages any more, and retention deletes its
  records. Returns what `Server.DomainEvents.ParkedStreamMessages.dismiss/4`
  returns, `{:error, :retired_consumer}` or `{:error, :unreadable_position}`.
  """
  @spec dismiss_parked_stream_message(String.t(), String.t(), String.t(), String.t()) ::
          {:ok, ParkedStreamMessageRow.t()} | {:error, term()}
  def dismiss_parked_stream_message(consumer, position, janus_admin, reason) do
    with_live_consumer_at(consumer, position, fn position ->
      fn ->
        ParkedStreamMessages.dismiss(consumer, position, janus_admin, reason, wake: false)
      end
      |> with_repo()
      |> print_outcome(fn _dismissed ->
        "Dismissed the parked stream message at position #{Position.to_string(position)} " <>
          "of consumer #{consumer}: the consumer never gets it again, and its record " <>
          "stays, closed, for the audit trail."
      end)
    end)
  end

  @doc """
  Prints the frozen Events of every consumer, one per line, and returns
  them (see `Server.DomainEvents.FrozenEvents.list/1`):

      bin/server eval "Server.Release.frozen_events()"

  Each line names the consumer, the Event, when it froze, its cause
  (`critical_failure`, a critical handler failed, or `out_of_order`, held
  back until the consumer reached its lower Event versions), how many
  stream messages it holds back, its head (the position to give
  `replay_parked_stream_message/3` and `dismiss_parked_stream_message/4`,
  its domain event type, Event version, envelope ID and status), the
  automatic retries
  of the head so far, when the next is due, whether the Janus admin was
  alerted, and the first line of the last error.
  """
  @spec frozen_events() :: [FrozenEvents.listed()]
  def frozen_events, do: print_frozen([], "of every consumer")

  @doc """
  Prints the frozen Events of `consumer` alone, as `frozen_events/0` does:

      bin/server eval 'Server.Release.frozen_events("bot")'
  """
  @spec frozen_events(String.t()) :: [FrozenEvents.listed()]
  def frozen_events(consumer) when is_binary(consumer),
    do: print_frozen([consumer: consumer], "of consumer #{consumer}")

  defp print_frozen(options, whose) do
    listed = with_repo(fn -> FrozenEvents.list(options) end)
    IO.puts("#{length(listed)} frozen Events #{whose}:")
    Enum.each(listed, &IO.puts(frozen_line(&1)))
    listed
  end

  defp frozen_line(%{frozen: frozen, head: head, held: held} = listed) do
    "- #{frozen.consumer} Event #{frozen.event_id}: frozen since " <>
      "#{DateTime.to_iso8601(frozen.frozen_at)}, cause #{frozen.cause}, holds back #{held} " <>
      "stream messages; " <>
      "#{head_text(head)}; #{frozen.retries} retries, #{next_retry(frozen.next_retry_at)}; " <>
      "#{alert_text(frozen, listed.alert_due_at)}; " <>
      "error: #{error_preview(frozen.last_error || head_error(head))}"
  end

  defp head_text(nil), do: "no head"

  defp head_text(%ParkedStreamMessageRow{} = head) do
    "head #{Position.to_string(Position.of(head))}: #{head.type}, " <>
      "#{event_version_text(head.event_version)}, envelope ID #{head.envelope_id}, " <>
      status_text(head)
  end

  defp event_version_text(nil), do: "no Event version"
  defp event_version_text(event_version), do: "Event version #{event_version}"

  defp head_error(nil), do: nil
  defp head_error(%ParkedStreamMessageRow{error: error}), do: error

  defp next_retry(nil), do: "no retry due while its replay has no outcome"
  defp next_retry(at), do: "next retry at #{DateTime.to_iso8601(at)}"

  # An Event frozen for order has no critical failure, and no alert, until
  # a replay of it fails.
  defp alert_text(%FrozenEventRow{critical_failure_at: nil}, _alert_due_at),
    do: "no critical failure, so no alert"

  defp alert_text(%FrozenEventRow{} = frozen, alert_due_at) do
    "critical failure since #{DateTime.to_iso8601(frozen.critical_failure_at)}, " <>
      alerted(frozen.alerted_at, alert_due_at)
  end

  defp alerted(nil, alert_due_at), do: "alert due at #{DateTime.to_iso8601(alert_due_at)}"
  defp alerted(at, _alert_due_at), do: "alerted at #{DateTime.to_iso8601(at)}"

  # Asked again while the replay sent before has no outcome: the consumer
  # may still be handling it.
  defp unanswered(%ParkedStreamMessageRow{unanswered_replay_sent_at: nil}), do: ""

  defp unanswered(%ParkedStreamMessageRow{} = replaying) do
    previous = replaying.replays - 1
    sent_at = DateTime.to_iso8601(replaying.unanswered_replay_sent_at)
    token = Position.to_string(Position.of(replaying))

    "\nThe previous request, replay #{previous}, was sent at #{sent_at} and has no outcome " <>
      "yet: the consumer may still be handling it, so it may handle the stream message at " <>
      "position #{token} twice."
  end

  defp print_outcome({:ok, record} = done, text) do
    IO.puts(text.(record))
    done
  end

  defp print_outcome({:error, refusal}, _text), do: print_refusal(refusal)

  # A retired consumer runs nowhere: nothing would act on what is asked
  # for it, and retention deletes its records at its next run. Otherwise
  # `fun` gets the position `text` names.
  defp with_live_consumer_at(consumer, text, fun) do
    if Retention.retired?(consumer) do
      IO.puts(
        "Refused: consumer #{consumer} is retired, nothing consumes its stream messages any " <>
          "more; outbox retention deletes its records at its next run."
      )

      {:error, :retired_consumer}
    else
      with_position(text, fun)
    end
  end

  defp with_position(text, fun) do
    case Position.parse(text) do
      {:ok, position} ->
        fun.(position)

      :error ->
        IO.puts(
          "Refused: #{inspect(text)} is not a position: give it as a listing or a log line " <>
            "writes it, <transaction>-<sequence>, such as 742-18."
        )

        {:error, :unreadable_position}
    end
  end

  defp print_refusal(refusal) do
    IO.puts("Refused: #{ParkedStreamMessages.why_refused(refusal)}.")
    {:error, refusal}
  end

  defp print_parked(options, whose) do
    parked = with_repo(fn -> ParkedStreamMessages.list(options) end)
    IO.puts("#{length(parked)} parked stream messages #{whose}, open or replaying:")
    Enum.each(parked, &IO.puts(parked_line(&1)))
    parked
  end

  defp parked_line(%ParkedStreamMessageRow{} = parked) do
    "- #{parked.consumer} #{Position.to_string(Position.of(parked))}: " <>
      "#{ParkedStreamMessages.describe(parked)}; #{status_text(parked)}" <>
      "#{dismissed_before(parked)}, #{why_parked(parked)}, " <>
      "#{parked.replays} replays; error: #{error_preview(parked.error)}"
  end

  # A held stream message waits while its Event is frozen; the consumer's
  # stream may have crashed on it too, which it keeps.
  defp why_parked(%ParkedStreamMessageRow{reason: "held"} = held) do
    "held back at #{DateTime.to_iso8601(held.parked_at)} while Event #{held.event_id} is " <>
      "frozen for #{held.consumer}#{crashed_too(held)}"
  end

  defp why_parked(%ParkedStreamMessageRow{} = parked),
    do: "parked at #{DateTime.to_iso8601(parked.parked_at)} after #{parked.crashes} crashes"

  defp crashed_too(%ParkedStreamMessageRow{crashes: nil}), do: ""
  defp crashed_too(%ParkedStreamMessageRow{crashes: crashes}), do: ", after #{crashes} crashes"

  defp status_text(%ParkedStreamMessageRow{status: "replaying"} = parked) do
    sent =
      if parked.replay_sent_at,
        do: "sent at #{DateTime.to_iso8601(parked.replay_sent_at)}, no outcome yet",
        else: "not sent yet"

    "replaying, asked for by #{parked.replay_requested_by} at " <>
      "#{DateTime.to_iso8601(parked.replay_requested_at)}, #{sent}"
  end

  defp status_text(%ParkedStreamMessageRow{status: status}), do: status

  # A record parked again after a dismissal keeps it, for the audit trail.
  defp dismissed_before(
         %ParkedStreamMessageRow{status: status, dismissed_by: janus_admin} = parked
       )
       when status != "dismissed" and is_binary(janus_admin),
       do: " (dismissed before by #{janus_admin}: #{parked.dismissal_reason})"

  defp dismissed_before(_parked), do: ""

  defp error_preview(nil), do: "none"

  defp error_preview(error) do
    [first_line | _rest] = String.split(error, "\n", parts: 2)

    if String.length(first_line) > @error_preview,
      do: String.slice(first_line, 0, @error_preview) <> "...",
      else: first_line
  end

  defp with_repo(fun) do
    load_app()
    {:ok, result, _started} = Ecto.Migrator.with_repo(Server.Repo, fn _repo -> fun.() end)
    result
  end

  defp reset_with(reset) do
    load_app()
    {:ok, cleared, _started} = Ecto.Migrator.with_repo(Server.Repo, fn _repo -> reset.() end)
    log_cleared(cleared)
    cleared
  end

  defp log_cleared([]), do: Logger.info("no consumer had a stream checkpoint to clear")

  # A retired consumer runs nowhere, so it reads nothing from the start: its
  # checkpoint is gone, as retention would have made it at its next run.
  defp log_cleared(cleared) do
    {retired, live} = Enum.split_with(cleared, &Retention.retired?/1)
    log_cleared_live(live)
    log_cleared_retired(retired)
  end

  defp log_cleared_live([]), do: :ok

  defp log_cleared_live(live) do
    Logger.info(
      "cleared the stream checkpoints of #{Enum.join(live, ", ")}: each reads the stream " <>
        "from the start of the outbox the next time it starts"
    )
  end

  defp log_cleared_retired([]), do: :ok

  defp log_cleared_retired(retired) do
    Logger.info(
      "cleared the stream checkpoint of #{Enum.join(retired, ", ")}, which is retired: no " <>
        "server reads it any more, and outbox retention deletes its records at each run anyway"
    )
  end

  # The outbox lives in Server.Repo: nothing to adopt when it is not among
  # the repos migrated (the release tests point :ecto_repos at a repo of
  # their own).
  defp adopt_restored_rows do
    if Server.Repo in repos(), do: adopt_restored_rows(Server.Repo), else: :ok
  end

  defp adopt_restored_rows(repo) do
    {:ok, _moved, _started} =
      Ecto.Migrator.with_repo(repo, fn _repo -> DomainEvents.adopt_restored_rows() end)

    :ok
  end

  defp repos do
    Application.fetch_env!(@app, :ecto_repos)
  end

  defp load_app do
    # Many platforms require SSL when connecting to the database
    {:ok, _started} = Application.ensure_all_started(:ssl)
    :ok = Application.ensure_loaded(@app)
  end
end
