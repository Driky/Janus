// Probes spike-lock-forum (created by setup.mjs) in five phases and prints
// one line per request plus a summary table:
//
//   0. the bot without its own overwrite on the forum;
//   1. the bot stripped to a regular member's permissions, as a member proxy;
//   2. the same proxy with posting re-allowed, to test the tag layer alone;
//   3. the bot with the minimal permission set, doing everything Janus does;
//   4. the minimal set minus one permission at a time.
//
//   node experiment.mjs          all phases
//   node experiment.mjs 3 4      only the phases named
//
// The proxy works because a member overwrite is applied last: denying the
// bot's own extra permissions on this one channel leaves it with exactly what
// spike-lock-member plus @everyone grant there. MANAGE_ROLES is never denied,
// so the bot can always rewrite its own overwrite; the forum is restored to
// the recommended overwrites at the end, even after a failure.
import { writeFileSync } from "node:fs";
import { api, GUILD_ID, must, names, P } from "./discord.mjs";
import {
  BOT_FORUM_ALLOW,
  botOverwrite,
  botUser,
  EVERYONE_FORUM_DENY,
  everyoneOverwrite,
  findForum,
  findMemberRole,
  guildOwnerId,
  PINNED,
  tagIds,
} from "./forum.mjs";

const bot = await botUser();
const ownerId = await guildOwnerId();
const forum = await findForum();
const role = await findMemberRole();
if (!forum || !role) {
  console.error("run setup.mjs first");
  process.exit(2);
}
const tags = tagIds(forum);
const botGuildPerms = BigInt((await must("GET", `/guilds/${GUILD_ID}/permissions/member/${bot.id}`)).permissions);
const results = [];
let phase = "";

// ---- permission plumbing -------------------------------------------------

async function setBotOverwrite(allow, deny) {
  await must("PUT", `/channels/${forum.id}/permissions/${bot.id}`, botOverwrite(bot.id, allow, deny));
}

async function setEveryoneDeny(deny) {
  await must("PUT", `/channels/${forum.id}/permissions/${GUILD_ID}`, everyoneOverwrite(deny));
}

/** The bot's computed permissions on the forum (threads use the forum's). */
async function botEffective() {
  const body = await must("GET", `/channels/${forum.id}/permissions/member/${bot.id}?implicit=false`);
  return BigInt(body.permissions);
}

/** What a member holding only @everyone and spike-lock-member gets on the forum. */
async function memberReference() {
  const body = await must("GET", `/channels/${forum.id}/permissions/role/${role.id}?implicit=false`);
  return BigInt(body.permissions);
}

/** Leaves the bot with `target` on the forum, plus MANAGE_ROLES to restore itself. */
async function narrowBotTo(target) {
  const allow = target & botGuildPerms;
  const deny = botGuildPerms & ~target & ~P.MANAGE_ROLES;
  await setBotOverwrite(allow, deny);
  const effective = await botEffective();
  const extra = effective & ~target;
  const missing = target & ~effective;
  console.log(`  bot now ${effective} on the forum; beyond target: [${names(extra)}]; missing: [${names(missing)}]`);
  results.push({ phase, action: "computed bot permissions", status: "info", detail: `${effective}; beyond target [${names(extra)}]` });
  return effective;
}

// ---- actions -------------------------------------------------------------

async function attempt(action, expected, method, path, body) {
  const { status, body: response } = await api(method, path, body);
  const embeds = Array.isArray(response?.embeds) ? response.embeds.length : response?.message?.embeds?.length;
  let detail = "";
  if (status >= 400) detail = `${response?.code} ${response?.message}`;
  else if (Array.isArray(response)) detail = `messages returned: ${response.length}`;
  else if (embeds !== undefined) detail = `embeds: ${embeds}`;
  const asExpected = expected.includes(status);
  console.log(`  ${asExpected ? "  " : "!!"} ${status} ${action} ${detail}`);
  results.push({ phase, action, method, path, status, expected: expected.join("/"), asExpected, detail });
  return { status, body: response };
}

function postPayload(name, appliedTags) {
  return {
    name,
    applied_tags: appliedTags,
    message: {
      content: "Status card stand-in",
      embeds: [{ title: name, description: "Going 0 · Interested 0" }],
      components: [{ type: 1, components: [{ type: 2, style: 1, custom_id: "spike-lock:interested", label: "Interested" }] }],
      allowed_mentions: { parse: [] },
    },
  };
}

const createPost = (label, name, appliedTags, expected) =>
  attempt(label, expected, "POST", `/channels/${forum.id}/threads`, postPayload(name, appliedTags));
const setTags = (label, thread, appliedTags, expected) =>
  attempt(label, expected, "PATCH", `/channels/${thread}`, { applied_tags: appliedTags });
const editStarter = (label, thread, expected) =>
  attempt(label, expected, "PATCH", `/channels/${thread}/messages/${thread}`, {
    content: "Status card stand-in, edited",
    embeds: [{ title: "Edited", description: "Going 1 · Interested 2" }],
  });
const reply = (label, thread, expected) =>
  attempt(label, expected, "POST", `/channels/${thread}/messages`, {
    content: `Reply naming <@${ownerId}> (mention suppressed)`,
    embeds: [{ description: "milestone stand-in" }],
    allowed_mentions: { parse: [] },
  });
const react = (label, thread, emoji, expected) =>
  attempt(label, expected, "PUT", `/channels/${thread}/messages/${thread}/reactions/${encodeURIComponent(emoji)}/@me`);
const addOwner = (label, thread, expected) =>
  attempt(label, expected, "PUT", `/channels/${thread}/thread-members/${ownerId}`);
const pinPost = (label, thread, pinned, expected) =>
  attempt(label, expected, "PATCH", `/channels/${thread}`, { flags: pinned ? PINNED : 0 });
const pinMessage = (label, thread, expected) =>
  attempt(label, expected, "PUT", `/channels/${thread}/messages/pins/${thread}`);
const readMessages = (label, thread, expected) =>
  attempt(label, expected, "GET", `/channels/${thread}/messages?limit=5`);
const closePost = (label, thread, expected) =>
  attempt(label, expected, "PATCH", `/channels/${thread}`, { applied_tags: [tags.done], locked: true, archived: true });

async function fixturePost(name, appliedTags = [tags.gauging]) {
  const thread = await must("POST", `/channels/${forum.id}/threads`, postPayload(name, appliedTags));
  return thread.id;
}

// ---- phases --------------------------------------------------------------

async function phaseBotWithoutOverwrite() {
  phase = "0 bot without its overwrite";
  console.log(`\n# ${phase}`);
  await must("DELETE", `/channels/${forum.id}/permissions/${bot.id}`);
  const effective = await botEffective();
  results.push({ phase, action: "computed bot permissions", status: "info", detail: `${effective}; SEND_MESSAGES ${effective & P.SEND_MESSAGES ? "present" : "absent"}` });
  await createPost("bot creates a post (role grants only)", "spike-lock-post no overwrite", [tags.gauging], [403]);
  await setBotOverwrite(BOT_FORUM_ALLOW, 0n);
}

async function phaseMemberProxy() {
  phase = "1 member proxy, production overwrites";
  console.log(`\n# ${phase}`);
  const openPost = await fixturePost("spike-lock-post member target");
  const lockedPost = await fixturePost("spike-lock-post locked");
  await must("PATCH", `/channels/${lockedPost}`, { locked: true });

  const reference = await memberReference();
  results.push({ phase, action: "regular member permissions (role endpoint)", status: "info", detail: `${reference}` });
  await narrowBotTo(reference);

  await createPost("member creates a post, no tag", "spike-lock-post by member", [], [403]);
  await createPost("member creates a post, moderated tag", "spike-lock-post by member", [tags.gauging], [403]);
  await createPost("member creates a post, unmoderated tag", "spike-lock-post by member", [tags.open], [403]);
  await reply("member replies in a post", openPost, [200]);
  await react("member reacts with a new emoji", openPost, "🎉", [204]);
  await react("member reacts with the default emoji", openPost, "👍", [204]);
  await attempt("member leaves (unfollows) the post", [204], "DELETE", `/channels/${openPost}/thread-members/@me`);
  await attempt("member joins (follows) the post", [204], "PUT", `/channels/${openPost}/thread-members/@me`);
  await addOwner("member adds someone to the post", openPost, [204]);
  await attempt("member removes someone from the post", [403], "DELETE", `/channels/${openPost}/thread-members/${ownerId}`);
  await readMessages("member reads the post", openPost, [200]);
  await setTags("creator without MANAGE_THREADS swaps moderated tags", openPost, [tags.scheduled], [403]);
  await setTags("creator without MANAGE_THREADS adds the unmoderated tag", openPost, [tags.gauging, tags.open], [200]);
  await attempt("creator without MANAGE_THREADS renames the post", [200], "PATCH", `/channels/${openPost}`, { name: "spike-lock-post renamed by creator" });
  await editStarter("author edits the starter message", openPost, [200]);
  await pinPost("member pins the post", openPost, true, [403]);
  await pinMessage("member pins a message", openPost, [403]);
  await attempt("member locks the post", [403], "PATCH", `/channels/${openPost}`, { locked: true });
  await reply("member replies in a locked post", lockedPost, [403]);
  await attempt("creator without MANAGE_THREADS archives the post", [200], "PATCH", `/channels/${openPost}`, { archived: true });
  return { openPost, lockedPost };
}

async function phaseTagLayerAlone() {
  phase = "2 member proxy, posting allowed (tag layer alone)";
  console.log(`\n# ${phase}`);
  await setEveryoneDeny(0n);
  await narrowBotTo(await memberReference());
  await createPost("member creates a post, no tag (REQUIRE_TAG)", "spike-lock-post by member", [], [400]);
  await createPost("member creates a post, moderated tag", "spike-lock-post by member", [tags.gauging], [403]);
  const own = await createPost("member creates a post, unmoderated tag", "spike-lock-post by member open tag", [tags.open], [201]);
  const ownPost = own.body.id;
  await setTags("creator with posting allowed adds a moderated tag", ownPost, [tags.open, tags.scheduled], [403]);
  await setTags("creator with posting allowed removes every tag", ownPost, [], [200, 400]);
  await attempt("creator with posting allowed renames the post", [200], "PATCH", `/channels/${ownPost}`, { name: "spike-lock-post renamed by member" });
  await attempt("creator with posting allowed archives the post", [200], "PATCH", `/channels/${ownPost}`, { archived: true });
  await setEveryoneDeny(EVERYONE_FORUM_DENY);
}

async function phaseBotMinimal({ lockedPost }) {
  phase = "3 bot with the minimal set";
  console.log(`\n# ${phase}`);
  await narrowBotTo(BOT_FORUM_ALLOW);
  await createPost("bot creates the Start here post, no tag", "spike-lock-start-here", [], [201, 400]);
  const created = await createPost("bot creates an event post with a moderated tag", "spike-lock-post event", [tags.gauging], [201]);
  const event = created.body.id;
  await setTags("bot changes moderated tags", event, [tags.scheduled], [200]);
  await editStarter("bot edits its starter message", event, [200]);
  await reply("bot posts a reply with a mention", event, [200]);
  await setTags("bot removes every tag (REQUIRE_TAG)", event, [], [200, 400]);
  await setTags("bot sets a moderated tag again", event, [tags.scheduled], [200]);
  await addOwner("bot adds someone to a post", event, [204]);
  await attempt("bot removes someone from a post", [204], "DELETE", `/channels/${event}/thread-members/${ownerId}`);
  await readMessages("bot reads the post without READ_MESSAGE_HISTORY", event, [200]);
  await unpinAll();
  const startHere = (await createPost("bot creates the Start here post, Start here tag", "spike-lock-start-here", [tags.startHere], [201])).body.id;
  await pinPost("bot pins the Start here post", startHere, true, [200]);
  await pinPost("bot pins a second post while one is pinned", event, true, [400]);
  await pinMessage("bot pins a message without PIN_MESSAGES", event, [403]);
  await narrowBotTo(BOT_FORUM_ALLOW | P.PIN_MESSAGES);
  await pinMessage("bot pins a message with PIN_MESSAGES only", event, [403]);
  await narrowBotTo(BOT_FORUM_ALLOW | P.PIN_MESSAGES | P.READ_MESSAGE_HISTORY);
  await pinMessage("bot pins a message with PIN_MESSAGES and READ_MESSAGE_HISTORY", event, [204]);
  await narrowBotTo(BOT_FORUM_ALLOW);
  await reply("bot replies in a locked post", lockedPost, [200]);
  await closePost("bot sets Done, locks and archives", event, [200]);
  return startHere;
}

async function unpinAll() {
  const { threads } = await must("GET", `/guilds/${GUILD_ID}/threads/active`);
  for (const thread of threads) {
    if (thread.parent_id === forum.id && thread.flags & PINNED) {
      await must("PATCH", `/channels/${thread.id}`, { flags: thread.flags & ~PINNED });
    }
  }
}

/** Unpins, tags Done, locks and archives a test post whatever state a variant left it in. */
async function closeWithFullSet(thread) {
  await narrowBotTo(BOT_FORUM_ALLOW);
  await api("PATCH", `/channels/${thread}`, { archived: false });
  await must("PATCH", `/channels/${thread}`, { flags: 0, applied_tags: [tags.done], locked: true, archived: true });
}

async function phaseNecessity(startHere) {
  const dropped = ["SEND_MESSAGES", "SEND_MESSAGES_IN_THREADS", "MANAGE_THREADS", "EMBED_LINKS"];
  phase = "4 setup";
  await narrowBotTo(BOT_FORUM_ALLOW);
  await pinPost("unpin the Start here post for the pin checks", startHere, false, [200]);
  for (const name of dropped) {
    phase = `4 minimal set without ${name}`;
    console.log(`\n# ${phase}`);
    await narrowBotTo(BOT_FORUM_ALLOW);
    const target = await fixturePost(`spike-lock-post without ${name}`);
    await narrowBotTo(BOT_FORUM_ALLOW & ~P[name]);
    await createPost("create a post with a tag", `spike-lock-post created without ${name}`, [tags.gauging], [201]);
    await setTags("change moderated tags", target, [tags.scheduled], [200]);
    await editStarter("edit the starter message", target, [200]);
    await reply("reply in the post", target, [200]);
    await addOwner("add someone to the post", target, [204]);
    await pinPost("pin the post", target, true, [200]);
    await closePost("set Done, lock and archive", target, [200]);
    await closeWithFullSet(target);
  }
  phase = "4 restore";
  await narrowBotTo(BOT_FORUM_ALLOW);
  await pinPost("re-pin the Start here post", startHere, true, [200]);
}

// Fixtures for a run that skips the phase which would have made them.
async function lockedFixture() {
  const lockedPost = await fixturePost("spike-lock-post locked");
  await must("PATCH", `/channels/${lockedPost}`, { locked: true });
  return { lockedPost };
}

async function pinnedStartHere() {
  const { threads } = await must("GET", `/guilds/${GUILD_ID}/threads/active`);
  const pinned = threads.find((t) => t.parent_id === forum.id && t.flags & PINNED);
  if (pinned) return pinned.id;
  const startHere = await fixturePost("spike-lock-start-here", [tags.startHere]);
  await must("PATCH", `/channels/${startHere}`, { flags: PINNED });
  return startHere;
}

// ---- run -------------------------------------------------------------------

const requested = process.argv.slice(2);
const runs = (n) => requested.length === 0 || requested.includes(n);

const member = await must("GET", `/guilds/${GUILD_ID}/members/${bot.id}`);
if (!member.roles.includes(role.id)) await must("PUT", `/guilds/${GUILD_ID}/members/${bot.id}/roles/${role.id}`);
try {
  if (runs("0")) await phaseBotWithoutOverwrite();
  const posts = runs("1") ? await phaseMemberProxy() : null;
  if (runs("2")) await phaseTagLayerAlone();
  const startHere = runs("3") ? await phaseBotMinimal(posts ?? (await lockedFixture())) : null;
  if (runs("4")) await phaseNecessity(startHere ?? (await pinnedStartHere()));
} finally {
  phase = "restore";
  await setEveryoneDeny(EVERYONE_FORUM_DENY);
  await setBotOverwrite(BOT_FORUM_ALLOW, 0n);
  await must("DELETE", `/guilds/${GUILD_ID}/members/${bot.id}/roles/${role.id}`);
  const final = await must("GET", `/channels/${forum.id}`);
  console.log(`\nforum restored: flags ${final.flags}, overwrites ${JSON.stringify(final.permission_overwrites)}`);
  if (process.env.SPIKE_RESULTS) writeFileSync(process.env.SPIKE_RESULTS, JSON.stringify(results, null, 2));
}

console.log("\n| Phase | Action | Status | Expected | Detail |\n| --- | --- | --- | --- | --- |");
for (const r of results) console.log(`| ${r.phase} | ${r.action} | ${r.status} | ${r.expected ?? ""} | ${r.detail ?? ""} |`);
