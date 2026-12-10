defmodule Bot.Discord.Infrastructure.StatusCardEditsSupervisor do
  @moduledoc """
  Supervises the status card edits: first
  `Bot.Discord.Infrastructure.StatusCardRedrawSupervisor`, the task
  supervisor the redraws run under, then
  `Bot.Discord.Infrastructure.StatusCardEdits`, under its name, which it
  hands the task supervisor as `:task_supervisor`.

  `one_for_all`: a crash of the edits also stops the redraws in flight,
  since the edits restarted know of none, and one left running could edit
  a card at the same time as the next redraw of it; a crash of the task
  supervisor restarts the edits too. The changes the edits waited to
  redraw are lost with them, until the next change to each
  event's roster or the organizer's Refresh, as when the bot stops.
  """

  use Supervisor

  alias Bot.Discord.Infrastructure.StatusCardEdits
  alias Bot.Discord.Infrastructure.StatusCardRedrawSupervisor

  @doc """
  Starts the task supervisor and the edits, with `edits_options`, the
  `StatusCardEdits` options but `:name` and `:task_supervisor`, which it
  sets.
  """
  @spec start_link([StatusCardEdits.option()]) :: Supervisor.on_start()
  def start_link(edits_options), do: Supervisor.start_link(__MODULE__, edits_options)

  @impl Supervisor
  def init(edits_options) do
    children = [
      StatusCardRedrawSupervisor,
      {StatusCardEdits,
       Keyword.merge(edits_options,
         name: StatusCardEdits,
         task_supervisor: StatusCardRedrawSupervisor
       )}
    ]

    Supervisor.init(children, strategy: :one_for_all)
  end
end
