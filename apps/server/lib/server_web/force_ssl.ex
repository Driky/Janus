defmodule ServerWeb.ForceSSL do
  @moduledoc """
  Tells which requests the production HTTPS redirect (`force_ssl` in
  `config/prod.exs`) leaves alone.

  Public traffic reaches the server through Coolify's proxy (Traefik), which
  terminates TLS and sets `X-Forwarded-Proto` on every request it forwards,
  overwriting any value the client sent. The web app and the bot call the
  server directly on the container network, at a URL such as
  `http://janus-server:4000`, so their requests carry no such header.
  Redirecting them would send them to `https://janus-server/...`, where
  nothing listens.
  """

  import Plug.Conn, only: [get_req_header: 2]

  @doc """
  True when the request did not come through the proxy: it has no
  `X-Forwarded-Proto` header.
  """
  @spec direct_request?(Plug.Conn.t()) :: boolean()
  def direct_request?(conn), do: get_req_header(conn, "x-forwarded-proto") == []
end
