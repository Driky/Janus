defmodule Server.Repo do
  # A sub-boundary of Server that Server does not export: only platform
  # modules and the Infrastructure layer of a context that lists it may use
  # the database, never the web layer, a Domain or an Application layer.
  use Boundary

  use Ecto.Repo,
    otp_app: :janus_server,
    adapter: Ecto.Adapters.Postgres
end
