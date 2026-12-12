defmodule Server.Application.DomainEventHandlers do
  @moduledoc """
  Every in-process handler of every domain event, classified once, in the
  composition root. `Server.Application` starts the application's
  `Server.DomainEvents.Bus` with this list.

  Each entry is `{name, :best_effort, module}`: the handler's name, which
  the logs use when it fails, its classification, and its
  `Server.DomainEvents.Handler` module, whose `handle/1` the bus calls with
  the `Server.DomainEvents.Published` domain event.

  The rule: a bus handler is best effort. It runs after its command
  committed, in a task the command's process waits for (so it adds to the
  command's latency), and it is lost if the node dies between the commit
  and the dispatch. An effect that must survive a crash is not a bus
  handler: it is driven from stored state, as the scheduler's jobs are,
  which read the events as stored and change each in a transaction of its
  own (the archiving of an event that took place, once its archiving
  delay has passed, is one), or it reads the outbox, which is the durable
  record of every domain event (the domain event stream the bot reads
  does).

  This module names handler modules of the contexts' Infrastructure layers
  as values, which only a composition root may do (see "Boundaries" in
  `apps/server/README.md`).
  """

  # While the list is empty, Dialyzer infers %{} and reports the spec below
  # as wider than the code. The spec states the shape entries must have.
  @dialyzer {:nowarn_function, wiring: 0}
  @spec wiring() :: %{module() => [{atom(), :best_effort, module()}]}
  def wiring, do: %{}
end
