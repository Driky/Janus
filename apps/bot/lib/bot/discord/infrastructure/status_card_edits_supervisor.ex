defmodule Bot.Discord.Infrastructure.StatusCardEditsSupervisor do
  @moduledoc """
  Supervises the status card edits: first
  `Bot.Discord.Infrastructure.StatusCardRedrawSupervisor`, the task
  supervisor the redraws run under, then
  `Bot.Discord.Infrastructure.StatusCardEdits`, under its name, which it
  hands the task supervisor as `:task_supervisor`.

  `one_for_all`: a crash of the edits also stops the redraws in flight,
  since the edits restarted know of none, so no two redraw tasks run at
  once for a card, though a request a stopped one left queued in Nostrum
  may still reach Discord after it; a crash of the task supervisor
  restarts the edits too. The changes the edits waited to redraw are lost
  with them, until the next change to each event's counts, tally or
  place, or the organizer's Refresh on its setup card, as when the bot stops,
  and so are the Discord servers they knew, which each card's next redraw
  reports again.

  Its restart intensity is explicit: 3 restarts in 5 seconds. Edits that
  keep crashing are restarted here first; past that, this supervisor
  gives up, and `Bot.Supervisor` restarts it, which counts as one restart
  there. `Bot.Supervisor` gives up in turn after 3 of its own restarts in
  5 seconds (OTP's defaults) and stops the bot, as it does for a domain
  event stream that keeps crashing, rather than stay up with no status
  card ever redrawn.
  """

  use Supervisor

  # The restart intensity, set here rather than left to the defaults (see
  # the moduledoc).
  @max_restarts 3
  @max_seconds 5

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

    Supervisor.init(children,
      strategy: :one_for_all,
      max_restarts: @max_restarts,
      max_seconds: @max_seconds
    )
  end
end
