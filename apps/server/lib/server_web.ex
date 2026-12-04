defmodule ServerWeb do
  @moduledoc """
  The entrypoint for defining the HTTP API: the router and
  its JSON controllers. The web UI is the separate SvelteKit app,
  so there are no HTML views here.

  This can be used in your application as:

      use ServerWeb, :controller

  The definitions below will be executed for every controller,
  component, etc, so keep them short and clean, focused
  on imports, uses and aliases.

  Do NOT define functions inside the quoted expressions
  below. Instead, define additional modules and import
  those modules here.

  `ServerWeb` is a boundary: it may call `Server` and the modules `Server`
  exports (each context's public API), never a context's internals or
  `Server.Repo`.
  """

  use Boundary, deps: [Server], exports: [Endpoint]

  def router do
    quote do
      use Phoenix.Router, helpers: false

      # Import common connection and controller functions to use in pipelines
      import Plug.Conn
      import Phoenix.Controller
    end
  end

  def controller do
    quote do
      use Phoenix.Controller, formats: [:json]

      import Plug.Conn

      unquote(verified_routes())
    end
  end

  def verified_routes do
    quote do
      use Phoenix.VerifiedRoutes,
        endpoint: ServerWeb.Endpoint,
        router: ServerWeb.Router
    end
  end

  @doc """
  When used, dispatch to the appropriate router or controller definition.
  """
  defmacro __using__(which) when is_atom(which) do
    apply(__MODULE__, which, [])
  end
end
