defmodule ServerWeb.DomainEventStreamController do
  use ServerWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias OpenApiSpex.Schema
  require Logger

  alias Server.DomainEvents.{Feed, Position}
  alias ServerWeb.{DomainEventStream, StreamPosition}
  alias ServerWeb.Schemas.{DomainEvent, ErrorResponse}

  operation :stream,
    operation_id: "streamDomainEvents",
    summary: "Stream the domain events the server publishes, as server-sent events",
    description:
      "Holds the connection open and sends every domain event recorded after the `Last-Event-ID` header, in order, then each new one as it is recorded. OpenAPI 3.0 cannot describe a stream of messages, so the `200` response gives the schema of one message's `data`.",
    parameters: [
      "Last-Event-ID": [
        in: :header,
        required: false,
        description:
          "The `id` of the last message the client handled, as an SSE client sends it when it reconnects: the stream resumes after that position. It is an opaque token, `<transaction>-<sequence>` in decimal digits (the transaction at most 18446744073709551615 and 20 digits, the sequence at most 9223372036854775807 and 19 digits; leading zeros are read, and count toward the digits), which the client sends back as it got it. Without it, or empty (as some SSE libraries send it on their first connect), the stream starts from the first domain event the server still holds, so a client without a stored position sees every domain event the server still holds again (delivery is at least once; the server deletes domain events past its retention window that every client with a checkpoint has read). A client that must not see domain events again keeps its position as a checkpoint on the server (`getConsumerPosition`, `saveConsumerPosition`) and sends it back here. A bare sequence of decimal digits (at most 9223372036854775807 and 20 digits, leading zeros included), the `id` an earlier server sent, is still read: the stream resumes after that sequence among the domain events recorded before positions were tokens, then sends every domain event recorded since, some of which the client may have handled already and skips by their envelope `id`. Anything else gets `400`, and so does a position of another database (the database was restored into a new cluster), after which the client reads from the start.",
        schema: %Schema{type: :string, pattern: "^([0-9]{1,20}(-[0-9]{1,19})?)?$"}
      ]
    ],
    responses: [
      ok:
        {"A `text/event-stream` that stays open. It starts with a `retry` field. Each message's `id` is an opaque position token, the value to send back as `Last-Event-ID`; a client must not parse it. Each message's `data` is one `DomainEvent` envelope as JSON; these messages have no `event` field, so the envelope's `type` tells them apart. One other kind of message is a replay, which a client that never reports crashes never gets: `event: replay`, no `id` (so it moves no `Last-Event-ID`), and data a `ParkedStreamMessageReplay` (see the components), a parked stream message of the requesting client a Janus admin asked to replay, sent once, out of the stream's order; the client dispatches its domain event and reports the outcome with `reportParkedStreamMessageReplay`. Two kinds concern Events frozen for the requesting client (`freezeEvent`): `event: held`, with an `id` and a `DomainEvent` envelope as data, a domain event about an Event frozen for the client, or an early one (a domain event of its Event with a lower `event_version` comes later in the stream), which the client holds back with `holdStreamMessage` rather than handle, so the server hands the Event's domain events on in the order the Event changed (a client that does not know this kind skips it and keeps its position, and so never handles an early domain event: every client must know it); and `event: resumed`, with no `id` and data a `FrozenEventResumeNotice` (see the components), sent once when a frozen Event resumed, after which the client redraws that Event. Comments (`: keep-alive`) arrive when the stream is quiet; a client ignores them. The server never sends an outbox row whose type has no `DomainEvent` variant; after such rows it may send a message with an `id` and no `data`, which carries no domain event and only moves the client's `Last-Event-ID` past them. A client skips the variants newer than its generated code, since the server deploys first.",
         "text/event-stream", DomainEvent},
      bad_request:
        {"The Last-Event-ID header is not one position the stream sent (nor a bare sequence an earlier server sent), or it is a position of another database, one whose transaction this database has not reached (the database was restored into a new cluster): the stream does not start, rather than start from a position the client did not ask for or wait for one it may never reach. A client then reads from the start of the stream, without the header.",
         "application/json", ErrorResponse}
    ]

  def stream(conn, _params) do
    with {:ok, position} <- last_event_id(conn),
         :ok <- refuse_foreign(position) do
      # The requesting API client is the consumer whose replays it sends.
      options = [consumer: Atom.to_string(conn.assigns.api_client)] ++ stream_options()
      DomainEventStream.serve(conn, position, options)
    else
      :error ->
        bad_request(conn, "Last-Event-ID must be " <> StreamPosition.accepted_forms())

      {:foreign, position} ->
        bad_request(
          conn,
          "Last-Event-ID #{StreamPosition.event_id(position)} is a position of another " <>
            "database: its transaction ID is one this database has not handed out yet " <>
            "(was the database restored?), so read from the start of the stream"
        )
    end
  end

  defp bad_request(conn, detail) do
    conn
    |> put_status(:bad_request)
    |> json(%{errors: %{detail: detail}})
  end

  # The poll and keep-alive intervals, which config/test.exs shortens.
  defp stream_options, do: Application.get_env(:janus_server, DomainEventStream, [])

  # Absent or empty, the stream starts from the beginning of the outbox.
  # Some SSE libraries send the header empty on their first connect, and an
  # empty Last-Event-ID is no position.
  defp last_event_id(conn) do
    case get_req_header(conn, "last-event-id") do
      [] -> {:ok, Position.start()}
      [""] -> {:ok, Position.start()}
      [value] -> StreamPosition.parse(value)
      _several -> :error
    end
  end

  # A position from another database (a restore into a new Postgres
  # cluster, another environment) would be served nothing until this
  # database's transaction IDs pass it, possibly millions of transactions
  # later: refused, so the client reads from the start. A safety net only:
  # it cannot catch every restore (see Feed.foreign?/1), so the Janus admin
  # still clears every consumer's checkpoint after one. The check reads the
  # database, which can be away for a moment; the stream is then served, as
  # the safe default, since the stream itself waits for the database and a
  # later reconnect checks again. Any other failure raises, as a read of
  # the stream would. A position in transaction 0 (the start, a bare
  # sequence an earlier server sent) is never another database's, since no
  # transaction has ID 0, so a fresh connect costs no query.
  defp refuse_foreign(%Position{transaction_id: 0}), do: :ok

  defp refuse_foreign(position) do
    if Feed.foreign?(position), do: {:foreign, position}, else: :ok
  rescue
    error ->
      if not Feed.retryable?(error), do: reraise(error, __STACKTRACE__)

      Logger.warning(
        "domain event stream could not check whether position " <>
          "#{StreamPosition.event_id(position)} comes from another database, " <>
          "so it serves it: " <> Exception.message(error)
      )

      :ok
  end
end
