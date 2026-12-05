defmodule ServerWeb.RequireApiToken do
  @moduledoc """
  Lets an API request through only when it carries a client's API token.
  The router puts it in the pipeline of the `/api` scope only, so `/health`
  stays open to Coolify's health check.

  A request it refuses gets `401` with the body `ServerWeb.ErrorJSON`
  renders, the `ErrorResponse` the API spec describes, and no controller
  runs.
  """

  @behaviour Plug

  import Plug.Conn

  require Logger

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(conn, _opts) do
    with [header] <- get_req_header(conn, "authorization"),
         {:ok, token} <- bearer_token(header),
         {:ok, client} <- client_for(token) do
      Logger.metadata(api_client: client)
      assign(conn, :api_client, client)
    else
      _refused -> refuse(conn)
    end
  end

  # RFC 7235: the scheme is case-insensitive. Anything but the scheme, one
  # space and a token without spaces is malformed.
  defp bearer_token(header) do
    case String.split(header, " ") do
      [scheme, token] when token != "" ->
        if String.downcase(scheme) == "bearer", do: {:ok, token}, else: :error

      _malformed ->
        :error
    end
  end

  # Compares the token with every client's, without stopping at a match, so
  # the time taken does not tell which client's token it is close to.
  defp client_for(token) do
    :janus_server
    |> Application.fetch_env!(:api_tokens)
    |> Enum.reduce(:error, fn {client, client_token}, found ->
      if Plug.Crypto.secure_compare(token, client_token) and found == :error,
        do: {:ok, client},
        else: found
    end)
  end

  defp refuse(conn) do
    conn
    |> put_resp_header("www-authenticate", "Bearer")
    |> put_status(:unauthorized)
    |> Phoenix.Controller.json(ServerWeb.ErrorJSON.render("401.json", %{}))
    |> halt()
  end
end
