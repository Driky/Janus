defmodule Bot.Discord.Infrastructure.HealthFile do
  @moduledoc """
  Keeps a file that says the bot is connected to Discord's gateway, for the
  container's health check: the bot listens on no port, so the check is a
  command run inside the container that looks at the file's age.

  Every interval it reads the shard sessions through the module given as
  `:gateway_sessions` (see `Bot.Discord.Infrastructure.GatewaySessions`)
  and, when `Bot.Discord.Infrastructure.GatewayHealth` counts the bot as
  connected, touches the file at `:path`; otherwise it removes it. It
  remembers the gun connection each session was on, for the next check: a
  session counts only on a connection the previous check saw, so a loop of
  reconnects, whose connections live less than a check interval, never
  counts.
  """

  use GenServer

  require Logger

  alias Bot.Discord.Infrastructure.GatewayHealth

  @typedoc """
  - `:path`: the health file.
  - `:interval`: milliseconds between two checks.
  - `:gateway_sessions`: the `GatewaySessions` implementation to read.
  """
  @type option ::
          {:path, Path.t()} | {:interval, pos_integer()} | {:gateway_sessions, module()}

  @spec start_link([option()]) :: GenServer.on_start()
  def start_link(options), do: GenServer.start_link(__MODULE__, options)

  @impl GenServer
  def init(options) do
    state = %{
      path: Keyword.fetch!(options, :path),
      interval: Keyword.fetch!(options, :interval),
      gateway_sessions: Keyword.fetch!(options, :gateway_sessions),
      connections: %{},
      read_error: nil
    }

    # A file left by an earlier run, such as one before Docker restarted the
    # container, says nothing about this one, which is not connected yet. A
    # failure is logged by the first check, which removes it again.
    _result = File.rm(state.path)

    schedule_check(state.interval)
    {:ok, state}
  end

  @impl GenServer
  def handle_info(:check, state) do
    {connected?, state} = read_connected(state)

    if connected? do
      state.path |> File.touch() |> log_failure("write", state.path)
    else
      state.path |> remove() |> log_failure("remove", state.path)
    end

    schedule_check(state.interval)
    {:noreply, state}
  end

  defp read_connected(state) do
    case state.gateway_sessions.list() do
      {:ok, sessions} ->
        connected? = GatewayHealth.connected?(sessions, state.connections, DateTime.utc_now())
        connections = GatewayHealth.connections(sessions)
        {connected?, %{state | connections: connections, read_error: nil}}

      # The connections seen before stay: one still there at the next read
      # has lived since then. gun connections are processes, whose pids are
      # not reused that soon.
      {:error, reason} ->
        log_read_error(reason, state.read_error)
        {false, %{state | read_error: reason}}
    end
  end

  # The same error check after check, such as a session waiting in Nostrum's
  # connection queue, is logged once: the missing health file shows it lasts.
  # A successful read ends the episode, so the next error is logged again.
  defp log_read_error(reason, reason), do: :ok

  defp log_read_error(reason, _previous_reason) do
    Logger.warning("Could not read the Discord gateway sessions: #{inspect(reason)}")
  end

  # No file is what removing it leads to anyway: the usual case while the
  # bot connects or reconnects.
  defp remove(path) do
    case File.rm(path) do
      {:error, :enoent} -> :ok
      result -> result
    end
  end

  # The health check then fails, which is what a Janus admin sees; the bot
  # itself keeps answering Discord.
  defp log_failure(:ok, _action, _path), do: :ok

  defp log_failure({:error, reason}, action, path) do
    reason_text = :file.format_error(reason)
    Logger.warning("Could not #{action} the health file #{path}: #{reason_text}")
  end

  defp schedule_check(interval) do
    _timer = Process.send_after(self(), :check, interval)
    :ok
  end
end
