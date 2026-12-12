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

  **Critical:** a handler is critical when it has a one-time effect that
  later handlers depend on, such as a direct message, a mention or a
  confirm request: skipping it loses the effect for good, and handling the
  Event's next domain events as if it had happened can be wrong. It is
  critical too when skipping it loses its effect for good because no
  later domain event of the Event would repair it, even if it converges:
  the `EventPublished` handler, whose post no later domain event draws
  without a click on it, the `EventCancelled` handler, whose post almost
  no later domain event of a cancelled Event redraws, and the
  `EventArchived` handler, whose post no domain event of a done Event
  comes after to redraw. It says so
  with `critical?/0`, returning true. When a critical handler fails on
  a domain event about an Event, the stream freezes that Event: it holds
  back that domain event and every later one about the Event, in order,
  until the server's retry of the first succeeds, or a Janus admin settles
  it (see `Bot.Discord.Infrastructure.DomainEventStream`). The
  `InterestDeclared` and `AttendanceConfirmed` handlers are critical by
  the first rule (`Bot.Discord.Infrastructure.InterestDeclaredHandler`,
  `Bot.Discord.Infrastructure.AttendanceConfirmedHandler`): following the
  event's post is a one-time effect no redraw repeats, and the messages
  later posted in the post rely on it. The `EventScheduled` handler is
  critical by both (`Bot.Discord.Infrastructure.EventScheduledHandler`):
  its confirm request is a one-time mention, and its drawing gives the
  post the Scheduled tag no later domain event redraws. So is the
  `EventRescheduled` handler
  (`Bot.Discord.Infrastructure.EventRescheduledHandler`): its request to
  confirm again is a one-time mention, and its drawing is the only one of
  the new date when nobody was Going, since no `RosterChanged` follows
  then. The `ParticipantWithdrew` handler is critical by the second
  (`Bot.Discord.Infrastructure.ParticipantWithdrewHandler`): its notice to
  the organizers is a one-time message no later domain event of the Event
  repeats. A handler that converges, and
  whose failure a later domain event repairs, as the `RosterChanged`,
  `ParticipationDeclined` and `PlaceSet` handlers' do, is not critical: it leaves
  `critical?/0` out, and its failure is logged and moved past, the next
  domain event about the same thing repairing what it missed. A critical
  handler fails only when its effect could still be had on a retry, and
  succeeds when there is nothing to do, or nothing a retry could do,
  since its failure holds back the Event.
  """

  alias Janus.Client.DomainEvent

  @callback handle_event(DomainEvent.t()) :: :ok | {:error, term()}

  @doc """
  Whether the handler is critical (see the moduledoc). Optional: a handler
  that leaves it out is not critical.
  """
  @callback critical?() :: boolean()

  @optional_callbacks critical?: 0
end
