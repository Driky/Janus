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

  @typedoc "The stream's `:base_url` and `:api_token`."
  @type connection :: [base_url: String.t(), api_token: String.t()]

  @doc "The checkpoint `consumer` saved, or `nil` when it saved none, or it was cleared."
  @callback load_stream_checkpoint(consumer :: String.t(), connection()) ::
              {:ok, String.t() | nil} | {:error, Error.reason()}

  @doc "Saves `position` as the checkpoint of `consumer`, replacing the one before."
  @callback save_stream_checkpoint(consumer :: String.t(), position :: String.t(), connection()) ::
              :ok | {:error, Error.reason()}

  @doc "Clears the checkpoint of `consumer`, so that it reads the stream from the start."
  @callback reset_stream_checkpoint(consumer :: String.t(), connection()) ::
              :ok | {:error, Error.reason()}
end
