defmodule ServerWeb.RequireBotForDiscordServer do
  @moduledoc """
  Lets a request state a Discord server (a `server` field in its body: the
  Discord server a member acts in and their admin rights there) only when
  it carries the bot's API token. Only the bot reads Discord interactions,
  and `Server.Identity` trusts the Discord server it is given, so this plug
  is where the rule holds: every controller action whose request body
  carries a Discord server must run it. `ServerWeb.EventController` runs
  it for every action but publishing and declaring interest, which take
  none, and a test that
  goes through the API spec checks that every operation whose request
  carries one refuses it from any other client.

  It runs after `ServerWeb.RequireApiToken`, which assigns the client, and
  before `OpenApiSpex.Plug.CastAndValidate`, so it reads the parsed body
  as it came, with string keys: a client other than the bot gets `403`
  for any `server` field, even one the spec would refuse, with the body
  `ServerWeb.ErrorJSON` renders, the `ErrorResponse` the API spec
  describes, and no controller action runs.
  """

  @behaviour Plug

  import Plug.Conn

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(%{body_params: %{"server" => _server}, assigns: %{api_client: client}} = conn, _opts)
      when client != :bot do
    conn
    |> put_status(:forbidden)
    |> Phoenix.Controller.json(ServerWeb.ErrorJSON.render("403.json", %{}))
    |> halt()
  end

  def call(conn, _opts), do: conn
end
