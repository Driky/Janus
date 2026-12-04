defmodule Bot.Application do
  @moduledoc false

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
