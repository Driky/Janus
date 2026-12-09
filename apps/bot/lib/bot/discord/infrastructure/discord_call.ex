defmodule Bot.Discord.Infrastructure.DiscordCall do
  @moduledoc """
  Guards a call to Discord whose crash must not be taken for a crash of
  the work around it, as the call that answers the member once a
  handler's work is done: a call that raises, exits or throws, as one to
  Nostrum's rate limiter that times out exits, comes back as `{:crashed,
  formatted}`, formatted by `Bot.Discord.Infrastructure.Crash`, without
  what it carried. Whether Discord got such a call is not known: the bot
  stopped waiting, which is not Discord refusing it.
  """

  alias Bot.Discord.Infrastructure.Crash

  @doc "Runs `call` and returns what it returned, or `{:crashed, formatted}` when it crashed."
  @spec guarded((-> result)) :: result | {:crashed, String.t()} when result: term()
  def guarded(call) do
    call.()
  catch
    kind, reason -> {:crashed, Crash.format_without_arguments(kind, reason, __STACKTRACE__)}
  end
end
