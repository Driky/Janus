defmodule ServerWeb.PingController do
  use ServerWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias ServerWeb.Schemas.PingResponse

  operation :show,
    operation_id: "ping",
    summary: "Check that the server answers",
    responses: [
      ok: {"The server answers", "application/json", PingResponse}
    ]

  def show(conn, _params) do
    json(conn, %{message: "pong"})
  end
end
