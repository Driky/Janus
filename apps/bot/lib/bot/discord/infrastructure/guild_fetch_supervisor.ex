defmodule Bot.Discord.Infrastructure.GuildFetchSupervisor do
  @moduledoc """
  The task supervisor the guild fetches of
  `Bot.Discord.Infrastructure.ActingMember` run under, unlinked from the
  interaction that waits for them, so a fetch that dies, killed included,
  never takes the interaction down with it. `Bot.Application` starts it,
  in tests too, under this module's name.
  """

  @doc false
  @spec child_spec(term()) :: Supervisor.child_spec()
  def child_spec(_arg) do
    Supervisor.child_spec({Task.Supervisor, name: __MODULE__}, id: __MODULE__)
  end
end
