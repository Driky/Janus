defmodule Bot.Test.StatusCardRedraws do
  @moduledoc """
  The status card edits as a domain event handler's test runs them: the
  options that start them, and the wait for their redraws to end.
  """

  # Test code, outside the bot's layers, as the server's test support is.
  use Boundary, top_level?: true, check: [in: false, out: false]

  import ExUnit.Assertions

  alias Bot.Discord.Infrastructure.StatusCardEdits

  @doc """
  The options of status card edits under their name, as the bot runs them,
  their redraws under `task_supervisor`, with `changes`.
  """
  @spec edits_options(pid(), keyword()) :: keyword()
  def edits_options(task_supervisor, changes \\ []) do
    Keyword.merge(
      [
        name: StatusCardEdits,
        task_supervisor: task_supervisor,
        window: 2_000,
        requests_per_second: 10,
        timeout: 15_000,
        discord_server_retention: 3_600_000
      ],
      changes
    )
  end

  @doc """
  Waits for every redraw under `task_supervisor` to end, so none calls a
  mock once the test is over.
  """
  @spec await_redraws(pid()) :: :ok
  def await_redraws(task_supervisor) do
    for redraw <- Task.Supervisor.children(task_supervisor) do
      monitor = Process.monitor(redraw)
      assert_receive {:DOWN, ^monitor, :process, ^redraw, _reason}
    end

    :ok
  end
end
