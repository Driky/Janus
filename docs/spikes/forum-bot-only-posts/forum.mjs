// The forum configuration under test: names, tags, and the overwrites the
// finding recommends. setup.mjs creates it, experiment.mjs probes it.
import { api, bits, GUILD_ID, must } from "./discord.mjs";

export const FORUM_NAME = "spike-lock-forum";
export const MEMBER_ROLE_NAME = "spike-lock-member";

export const GUILD_FORUM = 15;
export const REQUIRE_TAG = 1 << 4;
export const PINNED = 1 << 1;
export const OVERWRITE_ROLE = 0;
export const OVERWRITE_MEMBER = 1;

// The six status tags of docs/design.md (Forum layout), all moderated, plus
// one unmoderated tag that exists only to show what moderation protects.
export const STATUS_TAGS = ["Gauging interest", "Picking a date", "Scheduled", "Settling up", "Done", "Cancelled"];
export const OPEN_TEST_TAG = "Open (test only)";
// The forum requires a tag on every post, the bot's included, so the pinned
// "Start here" post carries its own moderated tag.
export const START_HERE_TAG = "Start here";

// Everything Janus does in the forum, on its own member overwrite.
export const BOT_FORUM_ALLOW = bits(
  "VIEW_CHANNEL",
  "SEND_MESSAGES",
  "SEND_MESSAGES_IN_THREADS",
  "MANAGE_THREADS",
  "EMBED_LINKS",
);

// Members: no new posts. Everything else is inherited from the server.
export const EVERYONE_FORUM_DENY = bits("SEND_MESSAGES");

// A typical "member" role, granted at server level: it must not beat the
// forum's @everyone deny.
export const MEMBER_ROLE_PERMISSIONS = bits(
  "VIEW_CHANNEL",
  "SEND_MESSAGES",
  "SEND_MESSAGES_IN_THREADS",
  "CREATE_PUBLIC_THREADS",
  "ADD_REACTIONS",
  "READ_MESSAGE_HISTORY",
  "EMBED_LINKS",
  "ATTACH_FILES",
);

export function everyoneOverwrite(deny = EVERYONE_FORUM_DENY) {
  return { id: GUILD_ID, type: OVERWRITE_ROLE, allow: "0", deny: deny.toString() };
}

export function botOverwrite(botId, allow = BOT_FORUM_ALLOW, deny = 0n) {
  return { id: botId, type: OVERWRITE_MEMBER, allow: allow.toString(), deny: deny.toString() };
}

export function forumCreatePayload(botId) {
  return {
    name: FORUM_NAME,
    type: GUILD_FORUM,
    topic: "Spike: only the bot creates posts and sets tags; members reply.",
    flags: REQUIRE_TAG,
    available_tags: [
      ...[...STATUS_TAGS, START_HERE_TAG].map((name) => ({ name, moderated: true })),
      { name: OPEN_TEST_TAG, moderated: false },
    ],
    default_reaction_emoji: { emoji_id: null, emoji_name: "👍" },
    permission_overwrites: [everyoneOverwrite(), botOverwrite(botId)],
  };
}

export async function findForum() {
  const channels = await must("GET", `/guilds/${GUILD_ID}/channels`);
  return channels.find((c) => c.name === FORUM_NAME && c.type === GUILD_FORUM) ?? null;
}

export async function findMemberRole() {
  const roles = await must("GET", `/guilds/${GUILD_ID}/roles`);
  return roles.find((r) => r.name === MEMBER_ROLE_NAME) ?? null;
}

export function tagIds(forum) {
  const byName = Object.fromEntries(forum.available_tags.map((t) => [t.name, t.id]));
  return {
    gauging: byName["Gauging interest"],
    scheduled: byName["Scheduled"],
    done: byName["Done"],
    open: byName[OPEN_TEST_TAG],
    startHere: byName[START_HERE_TAG],
  };
}

export async function botUser() {
  return must("GET", "/users/@me");
}

export async function guildOwnerId() {
  const guild = await must("GET", `/guilds/${GUILD_ID}`);
  return guild.owner_id;
}

export { api };
