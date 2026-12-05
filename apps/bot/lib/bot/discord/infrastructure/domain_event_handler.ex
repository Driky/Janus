defmodule Bot.Discord.Infrastructure.DomainEventHandler do
  @moduledoc """
  Reacts to one domain event the server published, as
  `Bot.Discord.Infrastructure.DomainEventStream` receives it from the
  server's event stream. It gets the event as the generated client decodes
  it, the struct of its `Janus.Client.DomainEvent` variant (such as
  `Janus.Client.RosterChanged`), which is why handlers live in the
  infrastructure layer: the client's structs never enter the application
  or domain layers. A handler translates what it needs into their terms.

  `Bot.Discord.Infrastructure.DomainEventDispatcher` calls every handler
  configured in `:domain_event_handlers` (see `config/config.exs`) for
  each event, in order of the stream; see it for how a failure is
  contained. A handler returns `:ok` once it did its work, or
  `{:error, reason}`.

  **Idempotent:** the bot may see an event twice. The stream skips an event
  whose envelope ID it handled recently, but it keeps those IDs in memory
  only, so a restart of the bot replays the whole outbox, and an ID it
  forgot (past its capacity) is handled again. A handler therefore must
  have the same effect when it gets the same event again; one that renders
  current state, as a status card does, already has.
  """

  alias Janus.Client.DomainEvent

  @callback handle_event(DomainEvent.t()) :: :ok | {:error, term()}
end
