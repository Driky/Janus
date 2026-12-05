defmodule ServerWeb.ConnCase do
  @moduledoc """
  This module defines the test case to be used by
  tests that require setting up a connection.

  Such tests rely on `Phoenix.ConnTest` and also
  import other functionality to make it easier
  to build common data structures and query the data layer.

  Finally, if the test case interacts with the database,
  we enable the SQL sandbox, so changes done to the database
  are reverted at the end of every test. If you are using
  PostgreSQL, you can even run database tests asynchronously
  by setting `use ServerWeb.ConnCase, async: true`, although
  this option is not recommended for other databases.
  """

  # Test support reaches into the Repo and the web layer on purpose, so it
  # is a top-level boundary with its checks turned off.
  use Boundary, top_level?: true, check: [in: false, out: false]

  use ExUnit.CaseTemplate

  using do
    quote do
      # The default endpoint for testing
      @endpoint ServerWeb.Endpoint

      use ServerWeb, :verified_routes

      # Import conveniences for testing with connections
      import Plug.Conn
      import Phoenix.ConnTest
      import ServerWeb.ConnCase
    end
  end

  @doc """
  Puts the API token of `client` (`:bot` or `:web`), as configured for the
  test environment, in the request's Authorization header.
  """
  def put_api_token(conn, client) do
    token = :janus_server |> Application.fetch_env!(:api_tokens) |> Keyword.fetch!(client)
    Plug.Conn.put_req_header(conn, "authorization", "Bearer " <> token)
  end

  setup tags do
    Server.DataCase.setup_sandbox(tags)
    {:ok, conn: Phoenix.ConnTest.build_conn()}
  end
end
