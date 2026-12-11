defmodule Bot.Test.CrashingDispatcher do
  @moduledoc """
  A dispatcher for the domain event stream's `:dispatcher` test seam: it
  raises on the domain events whose envelope IDs `crash_on/1` named, so
  that the stream process itself crashes on that stream message (the real
  dispatcher catches every handler failure), and hands every other one to
  `Bot.Discord.Infrastructure.DomainEventDispatcher`.

  The IDs live in the application environment, so a stream restarted by
  its supervisor crashes on them again, as it would on a real bug. The
  tests that use it are not async.
  """

  # Test code, outside the bot's layers, as the server's test support is.
  use Boundary, top_level?: true, check: [in: false, out: false]

  alias Bot.Discord.Infrastructure.DomainEventDispatcher

  @doc "Makes `dispatch/3` raise on the domain events of these envelope IDs, until the test ends."
  @spec crash_on([String.t()]) :: :ok
  def crash_on(envelope_ids) do
    Application.put_env(:bot, __MODULE__, envelope_ids)
    ExUnit.Callbacks.on_exit(fn -> Application.delete_env(:bot, __MODULE__) end)
  end

  @spec dispatch(struct(), String.t() | nil, keyword()) :: DomainEventDispatcher.result()
  def dispatch(event, position, options) do
    if event.id in Application.get_env(:bot, __MODULE__, []) do
      raise "the stream crashed on purpose on the domain event #{event.id}"
    else
      DomainEventDispatcher.dispatch(event, position, options)
    end
  end
end
