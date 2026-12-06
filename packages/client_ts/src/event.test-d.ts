// Type-level tests of the event operations in the generated client, the
// shapes the web app builds on. `vp check` type-checks them, in the
// pre-push gate and in CI; nothing runs at runtime.
import { expectTypeOf } from "vite-plus/test";

import type { components, paths } from "./openapi.ts";

type Event = components["schemas"]["Event"];
type DraftEventRequest = components["schemas"]["DraftEventRequest"];
type PublishEventRequest = components["schemas"]["PublishEventRequest"];
type GetEvent = paths["/api/events/{event_id}"]["get"];
type DraftEvent = paths["/api/events"]["post"];
type PublishEvent = paths["/api/events/{event_id}/publish"]["post"];

const eventId = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c";
const actingPersonId = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b";
const discordServerId = "1100000000000000001";

// The web app names its signed-in Person in the query; the bot's domain
// event handlers, acting for no Person, leave it out. The event is in the
// path, required.
expectTypeOf<GetEvent["parameters"]["query"]>().toEqualTypeOf<
  { acting_person_id?: string } | undefined
>();
expectTypeOf<GetEvent["parameters"]["path"]>().toEqualTypeOf<{ event_id: string }>();

// Every operation answers the same Event.
expectTypeOf<GetEvent["responses"][200]["content"]["application/json"]>().toEqualTypeOf<Event>();
expectTypeOf<DraftEvent["responses"][201]["content"]["application/json"]>().toEqualTypeOf<Event>();
expectTypeOf<
  PublishEvent["responses"][200]["content"]["application/json"]
>().toEqualTypeOf<Event>();

// An event has no date while interest is gauged or a poll is open.
expectTypeOf<Event["date"]>().toEqualTypeOf<string | null>();

// The whole lifecycle, so a later state needs no change in the web app's
// types.
expectTypeOf<Event["status"]>().toEqualTypeOf<
  | "draft"
  | "gauging_interest"
  | "picking_a_date"
  | "scheduled"
  | "took_place"
  | "settling_up"
  | "done"
  | "cancelled"
>();

export const calledForInterest: Event = {
  event_id: eventId,
  discord_server_id: discordServerId,
  status: "gauging_interest",
  title: "Picnic by the lake",
  description: "",
  date: null,
  organizer_ids: [actingPersonId],
};

export const unknownStatus: Event = {
  ...calledForInterest,
  // @ts-expect-error A status outside the lifecycle is not an event's.
  status: "postponed",
};

// The web app publishes with no Discord server: only the bot may state one.
export const publishFromTheWebApp: PublishEventRequest = { acting_person_id: actingPersonId };

// @ts-expect-error A draft states the Discord server it belongs to.
export const draftWithoutServer: DraftEventRequest = {
  acting_person_id: actingPersonId,
  title: "Picnic by the lake",
  description: "",
  date: "2027-06-12",
};
