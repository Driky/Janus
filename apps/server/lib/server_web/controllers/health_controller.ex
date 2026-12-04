defmodule ServerWeb.HealthController do
  use ServerWeb, :controller

  alias Server.Health

  def show(conn, _params) do
    case Health.check() do
      :ok ->
        json(conn, %{status: "ok"})

      {:error, _exception} ->
        conn
        |> put_status(:service_unavailable)
        |> json(%{status: "unavailable"})
    end
  end
end
