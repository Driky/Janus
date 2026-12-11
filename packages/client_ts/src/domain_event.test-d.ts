// Type-level tests of the domain events in the generated client. `vp check`
// type-checks them, in the pre-push gate and in CI; nothing runs at runtime.
// They name the variants they need only, so adding a domain event to the spec
// needs no change here.
import { expectTypeOf } from "vite-plus/test";

import type { components } from "./openapi.ts";

type DomainEvent = components["schemas"]["DomainEvent"];
type RosterChanged = components["schemas"]["RosterChanged"];
type EventCancelled = components["schemas"]["EventCancelled"];

const eventId = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c";
const eventVersion = 4;
const domainEventId = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b";
const occurredAt = "2026-12-05T10:00:00Z";

// Each variant is in the union under its own `type` literal, and that
// literal picks it out and nothing else.
expectTypeOf<Extract<DomainEvent, { type: "RosterChanged" }>>().toEqualTypeOf<RosterChanged>();
expectTypeOf<Extract<DomainEvent, { type: "EventCancelled" }>>().toEqualTypeOf<EventCancelled>();

export function cancelledEventId(event: DomainEvent): string | undefined {
  if (event.type !== "EventCancelled") {
    return undefined;
  }

  expectTypeOf(event).toEqualTypeOf<EventCancelled>();
  return event.data.event_id;
}

export const rosterChanged: DomainEvent = {
  type: "RosterChanged",
  id: domainEventId,
  event_id: eventId,
  event_version: eventVersion,
  occurred_at: occurredAt,
  data: { event_id: eventId },
};

export const unknownType: DomainEvent = {
  // @ts-expect-error A type the spec does not list is not a domain event.
  type: "GuestTeleported",
  id: domainEventId,
  event_id: eventId,
  event_version: eventVersion,
  occurred_at: occurredAt,
  data: { event_id: eventId },
};

// @ts-expect-error Every envelope field is required: here `id` is missing.
export const missingId: DomainEvent = {
  type: "RosterChanged",
  event_id: eventId,
  event_version: eventVersion,
  occurred_at: occurredAt,
  data: { event_id: eventId },
};

// @ts-expect-error A domain event about an Event names it in the envelope: here `event_id` is missing.
export const missingEventId: DomainEvent = {
  type: "RosterChanged",
  id: domainEventId,
  occurred_at: occurredAt,
  data: { event_id: eventId },
};

export const wrongPayload: DomainEvent = {
  type: "EventCancelled",
  id: domainEventId,
  event_id: eventId,
  event_version: eventVersion,
  occurred_at: occurredAt,
  // @ts-expect-error The payload holds `event_id` and nothing else.
  data: { eventId },
};
