defmodule Bot.Discord.Application.PingServer do
  @moduledoc """
  The use case behind `/ping`: pings the server and gives the reply for the
  member who asked.
  """

  alias Bot.Discord.Domain.ServerPing

  @doc """
  Pings the server through `server`, an implementation of
  `Bot.Discord.Application.Server`, and returns the reply text.
  """
  @spec run(module()) :: String.t()
  def run(server) do
    {:ok, message} = server.ping()
    ServerPing.reply({:answered, message})
  end
end
