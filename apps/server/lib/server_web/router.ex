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

  # After the token check, so the body of a request without a valid token
  # is never read: it gets 401 whatever its body, and an anonymous client
  # cannot make the server decode one.
  pipeline :parse_body do
    plug Plug.Parsers,
      parsers: [:urlencoded, :multipart, :json],
      pass: ["*/*"],
      json_decoder: Phoenix.json_library()
  end

  scope "/", ServerWeb do
    pipe_through [:api_spec, :api]

    get "/health", HealthController, :show
  end

  # The token check runs before content negotiation, so a request without a
  # valid token gets 401 before `accepts` could answer 406, and before the
  # body is parsed. The spec goes on the conn first, so the 401 can be
  # checked against it like any response.
  scope "/api", ServerWeb do
    pipe_through [:api_spec, :api_token, :api, :parse_body]

    get "/ping", PingController, :show
    post "/persons/discord", DiscordPersonController, :resolve
  end
end
