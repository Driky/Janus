defmodule Bot.CrashedRequestTransport do
  @moduledoc """
  A transport for the generated client (its `:client` option) whose
  request crashes, as one in Req or the query's encoder would: it answers
  `:request_crashed`, its details the crash formatted with the request's
  arguments, as `Janus.Client.Client` formats it, so the query, and what a
  member typed in it, are among them.
  """

  # Test code, outside the bot's layers, as the server's test support is.
  use Boundary, top_level?: true, check: [in: false, out: false]

  alias Janus.Client.Error

  @doc false
  def request(request),
    do:
      {:error,
       %Error{
         reason: :request_crashed,
         details: "** (ArgumentError) bad request: " <> inspect(request.query)
       }}
end
