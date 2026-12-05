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
    case get_req_header(conn, "authorization") do
      [] -> refuse(conn)
      _present -> conn
    end
  end

  defp refuse(conn) do
    conn
    |> put_status(:unauthorized)
    |> Phoenix.Controller.json(ServerWeb.ErrorJSON.render("401.json", %{}))
    |> halt()
  end
end
