defmodule ServerWeb.ConsumerPositionCheck do
  @moduledoc """
  Reads a position a consumer sends in a request's body (a checkpoint to
  save, the position of a crash), and refuses one the stream would refuse
  as `Last-Event-ID`: `422` for one it cannot read, `400` for a position
  of another database, `503` when the database was away while it checked.
  The operations that take one describe these answers alike.
  """

  require Logger

  alias Server.DomainEvents.{Feed, Position}
  alias ServerWeb.{RenderValidationErrors, StreamPosition}

  @typedoc "Why a position is refused."
  @opaque refusal ::
            :unreadable
            | {:foreign, Position.t()}
            | {:unchecked, Position.t(), Exception.t()}

  @doc """
  The position the token `value` names, once checked, or why it is
  refused, for `refuse/3`.
  """
  @spec check(String.t()) :: {:ok, Position.t()} | {:refused, refusal()}
  def check(value) do
    with {:ok, position} <- read(value),
         :ok <- refuse_foreign(position) do
      {:ok, position}
    else
      refusal -> {:refused, refusal}
    end
  end

  @doc """
  Answers the request with the refusal, saying in `nothing_done` what the
  server did not do (such as "saved nothing"), so the client knows.
  """
  @spec refuse(Plug.Conn.t(), refusal(), String.t()) :: Plug.Conn.t()
  # The spec's pattern lets through what is too large to be a position.
  def refuse(conn, :unreadable, _nothing_done) do
    message = RenderValidationErrors.position_rule()
    RenderValidationErrors.call(conn, [%{pointer: "/position", message: message}])
  end

  def refuse(conn, {:foreign, position}, _nothing_done) do
    conn
    |> Plug.Conn.put_status(:bad_request)
    |> Phoenix.Controller.json(%{
      errors: %{
        detail:
          "position #{StreamPosition.event_id(position)} is a position of another " <>
            "database: its transaction ID is one this database has not handed out yet " <>
            "(was the database restored?), so read from the start of the stream"
      }
    })
  end

  def refuse(conn, {:unchecked, position, error}, nothing_done) do
    detail =
      "the server could not check whether position #{StreamPosition.event_id(position)} " <>
        "is a position of another database, so it #{nothing_done}: try again"

    # The client hears what to do; the log adds why.
    Logger.warning(detail <> " (" <> Exception.message(error) <> ")")

    conn
    |> Plug.Conn.put_status(:service_unavailable)
    |> Phoenix.Controller.json(%{errors: %{detail: detail}})
  end

  defp read(value) do
    case StreamPosition.parse(value) do
      {:ok, position} -> {:ok, position}
      :error -> :unreadable
    end
  end

  # A position the stream would refuse as Last-Event-ID is not taken
  # either: saved, it would only get the consumer a 400 after a restart.
  # A position in transaction 0 is never another database's, since no
  # transaction has ID 0.
  #
  # The check reads the database, which can be away for a moment. The
  # stream serves a position it could not check, since the stream waits
  # for the database anyway and the next reconnect checks again; a request
  # takes the other side: once saved, an unchecked position is what the
  # consumer loads after a restart, so nothing is done, and the consumer
  # tries again. Any other failure raises, as the request would.
  defp refuse_foreign(%Position{transaction_id: 0}), do: :ok

  defp refuse_foreign(position) do
    if Feed.foreign?(position), do: {:foreign, position}, else: :ok
  rescue
    error ->
      if not Feed.retryable?(error), do: reraise(error, __STACKTRACE__)
      {:unchecked, position, error}
  end
end
