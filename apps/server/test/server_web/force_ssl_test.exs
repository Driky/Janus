defmodule ServerWeb.ForceSSLTest do
  # Runs requests through Plug.SSL with the `force_ssl` options that
  # config/prod.exs gives the endpoint, read from that file, so the test
  # follows the configuration instead of a copy of it. Tests run in the test
  # environment, where the endpoint has no `force_ssl` at all.
  use ExUnit.Case, async: true

  import Plug.Conn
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

  test "redirects a plain HTTP request that came through the proxy to HTTPS" do
    public_url = "http://janus.example/api/ping"
    proxy_header = {"x-forwarded-proto", "http"}
    expected_status = 301
    expected_location = "https://janus.example/api/ping"

    conn = public_url |> request(proxy_header) |> force_ssl()

    assert {conn.status, get_resp_header(conn, "location")} ==
             {expected_status, [expected_location]}
  end

  test "sets HSTS on an HTTPS request that came through the proxy" do
    public_url = "http://janus.example/api/ping"
    proxy_header = {"x-forwarded-proto", "https"}
    expected_hsts = ["max-age=31536000"]

    conn = public_url |> request(proxy_header) |> force_ssl()

    refute conn.halted
    assert get_resp_header(conn, "strict-transport-security") == expected_hsts
  end

  # The container health check calls /health over plain HTTP; a redirect
  # would mark a healthy instance as down.
  test "never redirects the health check, even through the proxy" do
    health_url = "http://janus.example/health"
    proxy_header = {"x-forwarded-proto", "http"}

    conn = health_url |> request(proxy_header) |> force_ssl()

    refute conn.halted
  end

  defp request(url), do: conn(:get, url)

  defp request(url, {header, value}), do: url |> request() |> put_req_header(header, value)

  defp force_ssl(conn) do
    options =
      @prod_config
      |> Config.Reader.read!(env: :prod)
      |> get_in([:janus_server, ServerWeb.Endpoint, :force_ssl])

    Plug.SSL.call(conn, Plug.SSL.init(options))
  end
end
