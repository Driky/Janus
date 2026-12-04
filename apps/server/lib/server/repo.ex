defmodule Server.Repo do
  use Ecto.Repo,
    otp_app: :janus_server,
    adapter: Ecto.Adapters.Postgres
end
