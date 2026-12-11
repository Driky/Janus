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
  handler: it is a consumer of the outbox, which is the durable record of
  every domain event (the domain event stream the bot reads is one).

  Those durable consumers that run in the server are listed here too, by
  `durable_consumers/0`, so every side effect of a domain event is
  classified in one place: each entry is `{consumer, :durable, module}`,
  the consumer's name, under which the outbox keeps its checkpoint, crash
  record and parked stream messages, and its
  `Server.DomainEvents.ConsumerHandler` module, which
  `Server.Application` runs in a `Server.DomainEvents.Consumer`.

  This module names handler modules of the contexts' Infrastructure layers
  as values, which only a composition root may do (see "Boundaries" in
  `apps/server/README.md`).
  """

  # While the list is empty, Dialyzer infers %{} and reports the spec below
  # as wider than the code. The spec states the shape entries must have.
  @dialyzer {:nowarn_function, wiring: 0}
  @spec wiring() :: %{module() => [{atom(), :best_effort, module()}]}
  def wiring, do: %{}

  # The name of a consumer that runs in the server. The API clients are the
  # keys of the :api_tokens config, plain atoms (bot, web) whose names hold
  # no colon, and a client's consumer is its own name: the "server:" prefix
  # keeps this one apart from every client, so no API token ever moves its
  # checkpoint, reports its crashes or closes its parked stream messages.
  @archive_when_took_place "server:archive_when_took_place"

  @doc """
  Every durable consumer of the outbox that runs in the server: archiving
  an event once it took place with no expenses, which must survive a
  crash between the commit of `EventTookPlace` and its dispatch, or the
  event would stay Took place for ever.
  """
  @spec durable_consumers() :: [{String.t(), :durable, module()}]
  def durable_consumers,
    do: [
      {@archive_when_took_place, :durable,
       Server.EventPlanning.Infrastructure.ArchiveWhenTookPlace}
    ]
end
