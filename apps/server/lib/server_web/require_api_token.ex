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
    with {:ok, header} <- authorization_header(conn),
         {:ok, token} <- bearer_token(header),
         {:ok, client} <- client_for(token) do
      Logger.metadata(api_client: client)
      assign(conn, :api_client, client)
    else
      {:refused, reason} -> refuse(conn, reason)
    end
  end

  defp authorization_header(conn) do
    case get_req_header(conn, "authorization") do
      [] -> {:refused, :no_header}
      [header] -> {:ok, header}
      _several -> {:refused, :malformed}
    end
  end

  # RFC 7235: the scheme is case-insensitive. Anything but the scheme, one
  # space and a token without spaces is malformed.
  defp bearer_token(header) do
    case String.split(header, " ") do
      [scheme, token] when token != "" ->
        if String.downcase(scheme) == "bearer", do: {:ok, token}, else: {:refused, :malformed}

      _malformed ->
        {:refused, :malformed}
    end
  end

  # Compares the token with every client's, without stopping at a match, so
  # the time taken does not tell which client's token it is close to.
  defp client_for(token) do
    matches =
      for {client, client_token} <- Application.fetch_env!(:janus_server, :api_tokens),
          Plug.Crypto.secure_compare(token, client_token),
          do: client

    case matches do
      [client | _same_token] -> {:ok, client}
      [] -> {:refused, :unknown_token}
    end
  end

  # The reason only: never the header or the token, which a client may have
  # sent by mistake to the wrong server, or nearly right. At info, not
  # warning: the public host gets internet scanners, which would bury real
  # warnings, and a misconfigured client of our own logs its own warning.
  defp refuse(conn, reason) do
    Logger.info("Refused an API request with #{reason_text(reason)}.")

    conn
    |> put_resp_header("www-authenticate", "Bearer")
    |> put_status(:unauthorized)
    |> Phoenix.Controller.json(ServerWeb.ErrorJSON.render("401.json", %{}))
    |> halt()
  end

  defp reason_text(:no_header), do: "no Authorization header"
  defp reason_text(:malformed), do: "a malformed Authorization header"
  defp reason_text(:unknown_token), do: "an unknown token"
end
