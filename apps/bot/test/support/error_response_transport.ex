defmodule Bot.ErrorResponseTransport do
  @moduledoc """
  A transport for the generated client (its `:client` option) that answers
  every request with an error response, a status outside 2xx that the
  operation lists. The spec lists none for the ping yet, so no real server
  can produce it.
  """

  # Test code, outside the bot's layers, as the server's test support is.
  use Boundary, top_level?: true, check: [in: false, out: false]

  alias Janus.Client.Error

  @status 503
  @details %{"errors" => %{"detail" => "Service Unavailable"}}

  @doc "The status of the error response it answers with."
  def status, do: @status

  @doc false
  def request(_request),
    do: {:error, %Error{reason: {:error_response, @status}, details: @details}}
end
