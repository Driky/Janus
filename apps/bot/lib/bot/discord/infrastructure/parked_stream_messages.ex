defmodule Bot.Discord.Infrastructure.ParkedStreamMessages do
  @moduledoc """
  Where `Bot.Discord.Infrastructure.DomainEventStream` reports what it
  cannot get past: a crash of its own process while it handled one stream
  message, which the server counts per consumer and, at the third in a row
  at one position, parks (it then saves the consumer's checkpoint at that
  position, so the stream resumes after it on its restart), and the outcome
  of a replay of a parked stream message a Janus admin asked for.
  `Bot.Discord.Infrastructure.ServerClient` implements it over the server's
  `/api/domain-events/consumers/{consumer}/crashes` and
  `/api/domain-events/consumers/{consumer}/parked/{position}/replay`; the
  stream's tests replace it with a mock.

  The position is the opaque token the stream sent, sent back as it came.
  Each callback takes the stream's connection (`:base_url` and
  `:api_token`), logs a failure once, with its cause, and returns only the
  reason.
  """

  alias Janus.Client.Error

  @typedoc """
  The stream's `:base_url` and `:api_token`, and optionally the `:timeout`
  of each call in ms (the stream's own carries none, so its calls take
  `Bot.Discord.Infrastructure.ServerClient.stream_call_timeout/0`).
  """
  @type connection :: [base_url: String.t(), api_token: String.t(), timeout: pos_integer()]

  @typedoc "What the server made of a crash: the crashes in a row it counted, and whether it parked."
  @type crash_report :: %{crashes: pos_integer(), parked: boolean()}

  @typedoc "How a replay went: handled (handler failures included), or failed with why."
  @type replay_outcome :: :handled | {:failed, String.t()}

  @doc """
  Reports that the stream process of `consumer` crashed while it handled
  the stream message at `position`, with the crash formatted by
  `Bot.Discord.Infrastructure.Crash.format_without_arguments/3`.
  """
  @callback report_stream_crash(
              consumer :: String.t(),
              position :: String.t(),
              error :: String.t(),
              connection()
            ) :: {:ok, crash_report()} | {:error, Error.reason()}

  @doc """
  Reports how replay number `replay` of the parked stream message at
  `position` went, the number echoed from the replay message, so that the
  server never lets the outcome of an earlier replay settle a newer one.
  """
  @callback report_replay(
              consumer :: String.t(),
              position :: String.t(),
              replay :: pos_integer(),
              replay_outcome(),
              connection()
            ) :: :ok | {:error, Error.reason()}
end
