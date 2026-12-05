defmodule Bot.Discord.Infrastructure.DomainEventStreamSupervisor do
  @moduledoc """
  Supervises the reading of the server's domain events: first
  `Bot.Discord.Infrastructure.DomainEventHandlerSupervisor`, the task
  supervisor the handlers run under, then
  `Bot.Discord.Infrastructure.DomainEventStream`, which it hands as the
  stream's `:task_supervisor`. `rest_for_one`: the stream restarts with the
  handler supervisor it dispatches to, never the other way round.

  It keeps the stream's restarts out of `Bot.Supervisor`'s own count: a
  stream that keeps crashing is restarted here, with the default intensity
  (3 restarts in 5 seconds), before this supervisor gives up and
  `Bot.Supervisor` restarts it, which counts as one restart there. The
  coupling that remains is deliberate: a stream that crashes within moments
  of every start, as on an event near the start of the outbox it cannot get
  past, still exhausts `Bot.Supervisor` after four rounds and stops the bot,
  Discord connection included, rather than leave the bot up without the
  server's events. Restarts only count within 5 seconds, though: a stream
  that crashes only after a long replay, as on an event deep in the outbox,
  never exhausts either supervisor. It keeps restarting and replaying the
  outbox to the handlers, which are idempotent, and each crash is logged.
  """

  use Supervisor

  alias Bot.Discord.Infrastructure.DomainEventHandlerSupervisor
  alias Bot.Discord.Infrastructure.DomainEventStream

  @doc """
  Starts the handler supervisor and the stream, with `stream_options`, the
  `DomainEventStream` options but `:task_supervisor`, which it sets.
  """
  @spec start_link([DomainEventStream.option()]) :: Supervisor.on_start()
  def start_link(stream_options), do: Supervisor.start_link(__MODULE__, stream_options)

  @impl Supervisor
  def init(stream_options) do
    children = [
      DomainEventHandlerSupervisor,
      {DomainEventStream,
       Keyword.put(stream_options, :task_supervisor, DomainEventHandlerSupervisor)}
    ]

    Supervisor.init(children, strategy: :rest_for_one)
  end
end
