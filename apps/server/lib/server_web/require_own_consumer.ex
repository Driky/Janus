defmodule ServerWeb.RequireOwnConsumer do
  @moduledoc """
  Lets a request through only when the `{consumer}` of its path is the
  requesting API client, and answers `403` otherwise, whatever its body.

  The consumers of the domain event stream are the API clients, each named
  after its client: the bot's is `"bot"`. So a typo cannot create a stale
  consumer that holds back retention, and the web app's token cannot move
  the bot's checkpoint, report its crashes or close its parked stream
  messages. The path's name is compared as a string, and never made an
  atom. Plug it before `OpenApiSpex.Plug.CastAndValidate`.
  """

  @behaviour Plug

  import Plug.Conn

  @impl Plug
  def init(options), do: options

  @impl Plug
  def call(%{path_params: %{"consumer" => consumer}} = conn, _options) do
    if consumer == Atom.to_string(conn.assigns.api_client) do
      conn
    else
      conn
      |> put_status(:forbidden)
      |> Phoenix.Controller.json(ServerWeb.ErrorJSON.render("403.json", %{}))
      |> halt()
    end
  end
end
