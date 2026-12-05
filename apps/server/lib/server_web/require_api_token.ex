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

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(conn, _opts) do
    with ["Bearer " <> token] <- get_req_header(conn, "authorization"),
         true <- known_token?(token) do
      conn
    else
      _refused -> refuse(conn)
    end
  end

  defp known_token?(token) do
    bot_token = :janus_server |> Application.fetch_env!(:api_tokens) |> Keyword.fetch!(:bot)
    Plug.Crypto.secure_compare(token, bot_token)
  end

  defp refuse(conn) do
    conn
    |> put_status(:unauthorized)
    |> Phoenix.Controller.json(ServerWeb.ErrorJSON.render("401.json", %{}))
    |> halt()
  end
end
