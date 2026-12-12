defmodule Bot.Discord.Infrastructure.StreamCheckpoints do
  @moduledoc """
  Where `Bot.Discord.Infrastructure.DomainEventStream` keeps its
  checkpoint: the position token of the last message it dealt with, held by
  the server per consumer, since the bot keeps nothing on disk.
  `Bot.Discord.Infrastructure.ServerClient` implements it over the server's
  `/api/domain-events/consumers/{consumer}/position`; the stream's tests
  replace it with a mock.

  The token is opaque: it goes back to the server as the stream sent it,
  never parsed or compared. Each callback takes the stream's connection
  (`:base_url` and `:api_token`), logs a failure once, with its cause, and
  returns only the reason.
  """

  alias Janus.Client.Error

  @typedoc """
  The stream's `:base_url` and `:api_token`, and optionally the `:timeout`
  of each call in ms (the stream's own carries none, so its calls take
  `Bot.Discord.Infrastructure.ServerClient.stream_call_timeout/0`).
  """
  @type connection :: [base_url: String.t(), api_token: String.t(), timeout: pos_integer()]

  @doc "The checkpoint `consumer` saved, or `nil` when it saved none, or it was cleared."
  @callback load_stream_checkpoint(consumer :: String.t(), connection()) ::
              {:ok, String.t() | nil} | {:error, Error.reason()}

  @doc "Saves `position` as the checkpoint of `consumer`, replacing the one before."
  @callback save_stream_checkpoint(consumer :: String.t(), position :: String.t(), connection()) ::
              :ok | {:error, Error.reason()}

  @doc "Clears the checkpoint of `consumer`, so that it reads the stream from the start."
  @callback reset_stream_checkpoint(consumer :: String.t(), connection()) ::
              :ok | {:error, Error.reason()}

  @doc """
  Whether the server refused the call for good, so that sending it again
  unchanged would be refused again: a `4xx` other than `408` (it timed the
  request out) and `429` (it limits the rate), which ask to try later.

  The client returns a status the operation lists as `{:error_response,
  status}` and any other, such as the `404` of a server too old to serve
  checkpoints, as `{:unexpected_status, status}`: both count. The
  operations list neither `408` nor `429`.
  """
  @spec refused?(Error.reason()) :: boolean()
  def refused?({:error_response, status}) when status in 400..499, do: true

  def refused?({:unexpected_status, status})
      when status in 400..499 and status not in [408, 429],
      do: true

  def refused?(_reason), do: false
end
