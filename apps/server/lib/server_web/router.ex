defmodule ServerWeb.Router do
  use ServerWeb, :router

  pipeline :api_spec do
    plug OpenApiSpex.Plug.PutApiSpec, module: ServerWeb.ApiSpec
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  pipeline :api_token do
    plug ServerWeb.RequireApiToken
  end

  scope "/", ServerWeb do
    pipe_through [:api_spec, :api]

    get "/health", HealthController, :show
  end

  # The token check runs before content negotiation, so a request without a
  # valid token gets 401 before `accepts` could answer 406. The spec goes on
  # the conn first, so the 401 can be checked against it like any response.
  scope "/api", ServerWeb do
    pipe_through [:api_spec, :api_token, :api]

    get "/ping", PingController, :show
    post "/persons/discord", DiscordPersonController, :resolve
  end
end
