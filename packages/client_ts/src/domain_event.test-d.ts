// Type-level tests of the domain events in the generated client. `vp check`
// type-checks them, in the pre-push gate and in CI; nothing runs at runtime.
import { expectTypeOf } from "vite-plus/test";

import type { components } from "./openapi.ts";

type DomainEvent = components["schemas"]["DomainEvent"];
type RosterChanged = components["schemas"]["RosterChanged"];
type EventCancelled = components["schemas"]["EventCancelled"];

const eventId = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c";
const domainEventId = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b";
const occurredAt = "2026-12-05T10:00:00Z";

// A union of the variants, each with its `type` as a literal: what lets a
// consumer narrow on it.
expectTypeOf<DomainEvent>().toEqualTypeOf<RosterChanged | EventCancelled>();
expectTypeOf<DomainEvent["type"]>().toEqualTypeOf<"RosterChanged" | "EventCancelled">();

export function variantOf(event: DomainEvent): RosterChanged | EventCancelled {
  switch (event.type) {
    case "RosterChanged":
      expectTypeOf(event).toEqualTypeOf<RosterChanged>();
      return event;
    case "EventCancelled":
      expectTypeOf(event).toEqualTypeOf<EventCancelled>();
      return event;
    default:
      // Every variant is handled above, so nothing is left here; a new
      // variant in the spec fails the type check until it is handled.
      expectTypeOf(event).toBeNever();
      return event;
  }
}

export const rosterChanged: DomainEvent = {
  type: "RosterChanged",
  id: domainEventId,
  occurred_at: occurredAt,
  data: { event_id: eventId },
};

export const unknownType: DomainEvent = {
  // @ts-expect-error A type the spec does not list is not a domain event.
  type: "GuestTeleported",
  id: domainEventId,
  occurred_at: occurredAt,
  data: { event_id: eventId },
};

// @ts-expect-error Every envelope field is required: here `id` is missing.
export const missingId: DomainEvent = {
  type: "RosterChanged",
  occurred_at: occurredAt,
  data: { event_id: eventId },
};

export const wrongPayload: DomainEvent = {
  type: "EventCancelled",
  id: domainEventId,
  occurred_at: occurredAt,
  // @ts-expect-error The payload holds `event_id` and nothing else.
  data: { eventId },
};
