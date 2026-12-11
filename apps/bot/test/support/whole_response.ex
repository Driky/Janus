defmodule Bot.Test.WholeResponse do
  @moduledoc """
  Bypass handlers that run to their end even when the client drops the
  connection while they answer.

  Cowboy shuts down the process of a request whose connection closed,
  and Bypass takes the shutdown of a handler that has not returned yet
  for its result: its check at the end of the test raises it, as
  `** (exit) shutdown`. The domain event stream drops a connection, or
  crashes, as soon as it reads what a test wrote to make it, and that
  can be before the handler that wrote it returned. A handler that traps
  exits gets the shutdown as a message instead, returns, and Bypass
  records its result.
  """

  # Test code, outside the bot's layers, as the server's test support is.
  use Boundary, top_level?: true, check: [in: false, out: false]

  @doc """
  The Bypass handler `handler`, run to its end whenever the client drops
  the connection.
  """
  @spec whole((Plug.Conn.t() -> Plug.Conn.t())) :: (Plug.Conn.t() -> Plug.Conn.t())
  def whole(handler) do
    fn conn ->
      Process.flag(:trap_exit, true)
      handler.(conn)
    end
  end
end
