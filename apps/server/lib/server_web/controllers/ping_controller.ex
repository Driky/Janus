defmodule ServerWeb.PingController do
  use ServerWeb, :controller

  def show(conn, _params) do
    json(conn, %{message: "pong"})
  end
end
