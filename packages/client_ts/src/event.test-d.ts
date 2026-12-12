// Type-level tests of the event operations in the generated client, the
// shapes the web app builds on. `vp check` type-checks them, in the
// pre-push gate and in CI; nothing runs at runtime.
import { expectTypeOf } from "vite-plus/test";

import type { components, paths } from "./openapi.ts";

type Event = components["schemas"]["Event"];
type DraftEventRequest = components["schemas"]["DraftEventRequest"];
type EventSchedule = NonNullable<Event["schedule"]>;
type PublishEventRequest = components["schemas"]["PublishEventRequest"];
type GetEvent = paths["/api/events/{event_id}"]["get"];
type DraftEvent = paths["/api/events"]["post"];
type PublishEvent = paths["/api/events/{event_id}/publish"]["post"];
type GetNewEventDefaults =
  paths["/api/persons/discord/{discord_user_id}/new-event-defaults"]["get"];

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

// An event has no start while interest is gauged or a poll is open; once it
// has one, its start, end, zone and duration come together.
expectTypeOf<Event["schedule"]>().toEqualTypeOf<EventSchedule | null>();
expectTypeOf<EventSchedule>().toEqualTypeOf<{
  starts_at: string;
  ends_at: string;
  time_zone: string;
  duration_minutes: number;
  tentative: boolean;
}>();

// The bot reads a new event's defaults for a member, in the Discord server
// they act in when there is one; a member with nothing to go on gets no zone.
// It also learns whether that Discord server has a forum channel, without
// which no event is drafted there.
expectTypeOf<GetNewEventDefaults["parameters"]["path"]>().toEqualTypeOf<{
  discord_user_id: string;
}>();
expectTypeOf<GetNewEventDefaults["parameters"]["query"]>().toEqualTypeOf<
  { discord_server_id?: string } | undefined
>();
expectTypeOf<GetNewEventDefaults["responses"][200]["content"]["application/json"]>().toEqualTypeOf<{
  time_zone: string | null;
  has_forum_channel: boolean;
}>();

// The Event version of the domain event that set the date people confirm
// for, none while the event is not scheduled.
expectTypeOf<Event["schedule_event_version"]>().toEqualTypeOf<number | null>();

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

// How the event starts, chosen when it is drafted.
expectTypeOf<Event["mode"]>().toEqualTypeOf<"fixed_date" | "call_for_interest">();

export const calledForInterest: Event = {
  event_id: eventId,
  discord_server_id: discordServerId,
  status: "gauging_interest",
  title: "Picnic by the lake",
  description: "",
  mode: "call_for_interest",
  schedule: null,
  schedule_event_version: null,
  place: null,
  forum_post: null,
  organizer_ids: [actingPersonId],
  organizers: [{ person_id: actingPersonId, display_name: "Ada", discord_user_id: null }],
  participation_counts: { declined: 0, going: 0, interested: 0 },
  frozen: false,
};

// A published event names its forum channel, and its post once recorded.
export const publishedWithoutPost: Event = {
  ...calledForInterest,
  forum_post: { forum_channel_id: "1578694137836732426", post_id: null },
};

export const unknownStatus: Event = {
  ...calledForInterest,
  // @ts-expect-error A status outside the lifecycle is not an event's.
  status: "postponed",
};

// The web app publishes with no Discord server: only the bot may state one.
export const publishFromTheWebApp: PublishEventRequest = { acting_person_id: actingPersonId };

// A draft states its mode, its start on the wall clock of a zone, and a key
// that makes a retry draft once.
export const draftFromTheBot: DraftEventRequest = {
  acting_person_id: actingPersonId,
  server: { discord_server_id: discordServerId, administrator: false },
  title: "Picnic by the lake",
  description: "",
  mode: "fixed_date",
  schedule: {
    starts_at_local: "2027-06-12T18:00",
    time_zone: "Europe/Paris",
    duration_minutes: 180,
  },
  idempotency_key: "discord-interaction:1300000000000000020",
};

// @ts-expect-error A draft states the Discord server it belongs to.
export const draftWithoutServer: DraftEventRequest = {
  acting_person_id: actingPersonId,
  title: "Picnic by the lake",
  description: "",
  mode: "fixed_date",
  schedule: {
    starts_at_local: "2027-06-12T18:00",
    time_zone: "Europe/Paris",
    duration_minutes: 180,
  },
  idempotency_key: "discord-interaction:1300000000000000020",
};
