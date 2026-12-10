defmodule Bot.Discord.Infrastructure.StatusCardRedrawSupervisor do
  @moduledoc """
  The task supervisor the redraws of status cards run under, one task per
  redraw (see `Bot.Discord.Infrastructure.StatusCardEdits`), unlinked from
  the status card edits, so a redraw that dies never takes them down with
  it. `Bot.Discord.Infrastructure.StatusCardEditsSupervisor` starts it
  before the status card edits, under this module's name.
  """

  @doc false
  @spec child_spec(term()) :: Supervisor.child_spec()
  def child_spec(_arg) do
    Supervisor.child_spec({Task.Supervisor, name: __MODULE__}, id: __MODULE__)
  end
end
