defmodule ServerWeb.Router do
  use ServerWeb, :router

  pipeline :api do
    plug :accepts, ["json"]
  end

  scope "/", ServerWeb do
    pipe_through :api

    get "/health", HealthController, :show
  end

  scope "/api", ServerWeb do
    pipe_through :api

    get "/ping", PingController, :show
  end
end
