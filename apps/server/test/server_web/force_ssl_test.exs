defmodule ServerWeb.ForceSSLTest do
  # Runs requests through Plug.SSL with the `force_ssl` options that
  # config/prod.exs gives the endpoint, read from that file, so the test
  # follows the configuration instead of a copy of it. Tests run in the test
  # environment, where the endpoint has no `force_ssl` at all.
  use ExUnit.Case, async: true

  import Plug.Test

  @prod_config "config/prod.exs"

  # Inside the deployment, the web app and the bot call the server on the
  # container network, at a URL such as http://server:4000, with no proxy in
  # between.
  test "serves a plain HTTP request from the container network without redirecting" do
    internal_url = "http://server:4000/api/ping"

    conn = internal_url |> request() |> force_ssl()

    refute conn.halted
  end

  defp request(url), do: conn(:get, url)

  defp force_ssl(conn) do
    options =
      @prod_config
      |> Config.Reader.read!(env: :prod)
      |> get_in([:janus_server, ServerWeb.Endpoint, :force_ssl])

    Plug.SSL.call(conn, Plug.SSL.init(options))
  end
end
