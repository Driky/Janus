defmodule Bot.Application do
  @moduledoc false

  # The composition root: it starts the Discord context, so it sits beside
  # it as a boundary of its own. It names the context's supervised processes
  # (the consumer) without the context exporting them, which only the
  # composition root may do (see Bot.Discord).
  #
  # The adapters the consumer uses (the server port and Discord's REST API)
  # are wired in config/config.exs instead: Nostrum starts the consumer
  # without arguments and calls it in a new process for each event, so the
  # application environment is the only way to hand them over.
  use Boundary, deps: [Bot.Discord]

  use Application

  @impl true
  def start(_type, _args) do
    children = discord_children(Application.fetch_env!(:bot, :connect_to_discord))

    Supervisor.start_link(children, strategy: :one_for_one, name: Bot.Supervisor)
  end

  # Nostrum itself is not started in tests (see mix.exs), so neither is the
  # consumer that joins its event stream.
  defp discord_children(true = _connect_to_discord), do: [Bot.Discord.Infrastructure.Consumer]
  defp discord_children(false = _connect_to_discord), do: []
end
