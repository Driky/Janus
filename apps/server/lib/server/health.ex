defmodule Server.Health do
  @moduledoc """
  Tells whether the server can do its work: the database must answer a query.
  """

  require Logger

  alias Server.Repo

  @spec check() :: :ok | {:error, Exception.t()}
  def check do
    case Repo.query("SELECT 1") do
      {:ok, _result} ->
        :ok

      {:error, exception} ->
        reason = Exception.message(exception)
        Logger.warning("Database health check failed: #{reason}")
        {:error, exception}
    end
  end
end
