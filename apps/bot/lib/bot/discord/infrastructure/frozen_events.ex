defmodule Bot.Discord.Infrastructure.FrozenEvents do
  @moduledoc """
  Where `Bot.Discord.Infrastructure.DomainEventStream` freezes an Event and
  holds back its stream messages: once a critical handler (see
  `Bot.Discord.Infrastructure.DomainEventHandler`) failed on a domain event
  about an Event, the server freezes that Event for the consumer and keeps
  that stream message and every later one about it, as held parked stream
  messages, in order, until its retries and resume hand them on again.
  `Bot.Discord.Infrastructure.ServerClient` implements it over the server's
  `/api/domain-events/consumers/{consumer}/frozen-events` (`freezeEvent`)
  and `/api/domain-events/consumers/{consumer}/held`
  (`holdStreamMessage`); the stream's tests replace it with a mock.

  In both, the server saves the consumer's checkpoint at the position, in
  the same transaction, so the stream moves its position in memory without
  saving it again. The position is the opaque token the stream sent, sent
  back as it came. Each callback takes the stream's connection
  (`:base_url` and `:api_token`), logs a failure once, with its cause, and
  returns only the reason: the stream then crashes on that stream message,
  since it must never move past one the server did not record.
  """

  alias Janus.Client.Error

  @typedoc """
  The stream's `:base_url` and `:api_token`, and optionally the `:timeout`
  of each call in ms (the stream's own carries none, so its calls take
  `Bot.Discord.Infrastructure.ServerClient.stream_call_timeout/0`).
  """
  @type connection :: [base_url: String.t(), api_token: String.t(), timeout: pos_integer()]

  @doc """
  Freezes the Event `event_id` for `consumer`, whose critical handlers
  failed with `error` on the stream message at `position`.
  """
  @callback freeze_event(
              consumer :: String.t(),
              position :: String.t(),
              event_id :: String.t(),
              error :: String.t(),
              connection()
            ) :: :ok | {:error, Error.reason()}

  @doc """
  Holds back the stream message at `position`, about the Event `event_id`:
  `{:ok, :held}` when the Event is frozen for `consumer`, `{:ok,
  :not_frozen}` when it is not (it resumed meanwhile), and the stream then
  handles it as any other.
  """
  @callback hold_stream_message(
              consumer :: String.t(),
              position :: String.t(),
              event_id :: String.t(),
              connection()
            ) :: {:ok, :held | :not_frozen} | {:error, Error.reason()}
end
