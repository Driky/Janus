defmodule Bot.Discord.Infrastructure.DomainEventHandler do
  @moduledoc """
  Reacts to one domain event the server published, as
  `Bot.Discord.Infrastructure.DomainEventStream` receives it from the
  server's domain event stream. It gets the domain event as the generated
  client decodes it, the struct of its `Janus.Client.DomainEvent` variant
  (such as `Janus.Client.RosterChanged`), which is why handlers live in
  the infrastructure layer: the client's structs never enter the
  application or domain layers. A handler translates what it needs into
  their terms.

  `Bot.Discord.Infrastructure.DomainEventDispatcher` calls every handler
  configured in `:domain_event_handlers` (see `config/config.exs`) for
  each domain event, in order of the stream; see it for how a failure is
  contained. A handler returns `:ok` once it did its work, or
  `{:error, reason}`.

  **Idempotent:** the bot may see a domain event twice. The stream saves
  its position on the server after every stream message, so a restart
  resumes after the last one it saved, but a crash between a handler's
  effect and that save hands the stream message in flight on again; so
  does a read from the start, after the server refused the bot's position,
  or after a restore. The stream skips a domain event whose envelope ID it
  handled recently, but it keeps those IDs in memory only, so they are
  gone after a restart, and an ID it forgot (past its capacity) is handled
  again. A handler therefore must have the same effect when it gets the
  same domain event again; one that renders current state, as a status
  card does, already has.
  """

  alias Janus.Client.DomainEvent

  @callback handle_event(DomainEvent.t()) :: :ok | {:error, term()}
end
