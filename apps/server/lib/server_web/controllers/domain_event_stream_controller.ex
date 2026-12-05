defmodule ServerWeb.DomainEventStreamController do
  use ServerWeb, :controller

  def stream(conn, _params) do
    send_resp(conn, :not_implemented, "")
  end
end
