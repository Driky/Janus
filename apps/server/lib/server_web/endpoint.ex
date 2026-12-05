defmodule ServerWeb.Endpoint do
  use Phoenix.Endpoint, otp_app: :janus_server

  # Code reloading can be explicitly enabled under the
  # :code_reloader configuration of your endpoint.
  if code_reloading? do
    plug Phoenix.CodeReloader
    plug Phoenix.Ecto.CheckRepoStatus, otp_app: :janus_server
  end

  plug Plug.RequestId
  # Logs each request at info ("GET /api/ping", then "Sent 200 in ..."),
  # except the health check's: Coolify calls /health every few seconds, which
  # would bury everything else in the production log. A route's own `log:
  # false` would not do: it only silences the router's "Processing with"
  # line, which is at debug anyway.
  plug Plug.Telemetry, event_prefix: [:phoenix, :endpoint], log: {__MODULE__, :log_level, []}

  plug Plug.Parsers,
    parsers: [:urlencoded, :multipart, :json],
    pass: ["*/*"],
    json_decoder: Phoenix.json_library()

  plug Plug.Head
  plug ServerWeb.Router

  @doc false
  @spec log_level(Plug.Conn.t()) :: Logger.level() | false
  def log_level(%Plug.Conn{path_info: ["health"]}), do: false
  def log_level(_conn), do: :info
end
