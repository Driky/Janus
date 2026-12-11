defmodule Server.EventPlanning.Application.LatestTimeZone do
  @moduledoc """
  The time zone of the event drafted last in a Discord server that has
  one, a call for interest with no date having none: what the form of a
  new event
  there is prefilled with when its organizer remembers no zone of their
  own.
  """

  alias Server.EventPlanning.Domain.DiscordServerId

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`. A value that is no Discord
  server ID names a server where no event was drafted.
  """
  @spec run(module(), term()) :: {:ok, String.t() | nil}
  def run(events, discord_server_id) do
    case DiscordServerId.new(discord_server_id) do
      {:ok, discord_server_id} -> {:ok, events.latest_time_zone(discord_server_id)}
      {:error, {:invalid, _message}} -> {:ok, nil}
    end
  end
end
