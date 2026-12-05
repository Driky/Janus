defmodule Bot.Application do
  @moduledoc false

  # The composition root: it starts the Discord context, so it sits beside
  # it as a boundary of its own. It names the context's supervised processes
  # (the consumer and the health file process) without the context exporting
  # them, which only the composition root may do (see Bot.Discord).
  #
  # The adapters the consumer uses (the server port and Discord's REST API)
  # are wired in config/config.exs instead: Nostrum starts the consumer
  # without arguments and calls it in a new process for each event, so the
  # application environment is the only way to hand them over.
  use Boundary, deps: [Bot.Discord]

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      # The guild fetches run under it, so it starts in tests as well.
      Bot.Discord.Infrastructure.GuildFetchSupervisor
      | discord_children(Application.fetch_env!(:bot, :connect_to_discord))
    ]

    Supervisor.start_link(children, strategy: :one_for_one, name: Bot.Supervisor)
  end

  # Nostrum itself is not started in tests (see mix.exs), so neither is the
  # consumer that joins its event stream, nor the health file process that
  # reads its shard sessions.
  defp discord_children(true = _connect_to_discord) do
    health_file_options =
      :bot
      |> Application.fetch_env!(:health_file)
      |> Keyword.put(:gateway_sessions, Application.fetch_env!(:bot, :gateway_sessions))

    [
      Bot.Discord.Infrastructure.Consumer,
      {Bot.Discord.Infrastructure.HealthFile, health_file_options}
    ]
  end

  defp discord_children(false = _connect_to_discord), do: []
end
