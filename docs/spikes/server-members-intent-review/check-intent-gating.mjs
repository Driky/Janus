// Checks, over REST only, what the bot can see about members and post
// followers with the application's current privileged intent settings.
//
// Usage: DISCORD_BOT_TOKEN=... DISCORD_TEST_GUILD_ID=... node check-intent-gating.mjs
// (behind a TLS-intercepting proxy, also set NODE_EXTRA_CA_CERTS).
//
// Side effects in the guild: creates one public thread named
// "spike-intent-thread-membership" in the guild's "general" text channel (or
// its first text channel), adds the guild owner to it, then tries to remove
// the owner again (needs Manage Threads). The thread is left in place.
// About 13 requests; no gateway connection.

const API = "https://discord.com/api/v10";
const THREAD_NAME = "spike-intent-thread-membership";
const INTENT_FLAGS = {
  GATEWAY_PRESENCE: 1 << 12,
  GATEWAY_PRESENCE_LIMITED: 1 << 13,
  GATEWAY_GUILD_MEMBERS: 1 << 14,
  GATEWAY_GUILD_MEMBERS_LIMITED: 1 << 15,
  VERIFICATION_PENDING_GUILD_LIMIT: 1 << 16,
  GATEWAY_MESSAGE_CONTENT: 1 << 18,
  GATEWAY_MESSAGE_CONTENT_LIMITED: 1 << 19,
};

const token = process.env.DISCORD_BOT_TOKEN;
const guildId = process.env.DISCORD_TEST_GUILD_ID;
if (!token || !guildId) {
  console.error("Set DISCORD_BOT_TOKEN and DISCORD_TEST_GUILD_ID.");
  process.exit(2);
}

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

// One request, retried after a 429 as long as Discord asks; logs the method,
// path, status and Discord's error code so the output is the evidence.
async function call(method, path, body) {
  for (;;) {
    const response = await fetch(`${API}${path}`, {
      method,
      headers: {
        Authorization: `Bot ${token}`,
        "Content-Type": "application/json",
        "User-Agent": "DiscordBot (https://github.com/Driky/Janus, spike)",
      },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const text = await response.text();
    const json = text ? JSON.parse(text) : null;
    if (response.status === 429) {
      const waitSeconds = json?.retry_after ?? Number(response.headers.get("retry-after") ?? 1);
      console.log(`  429 on ${method} ${path} (global: ${json?.global}), waiting ${waitSeconds}s`);
      await sleep(waitSeconds * 1000 + 100);
      continue;
    }
    const error = response.ok ? "" : ` code=${json?.code} message="${json?.message}"`;
    console.log(`${method} ${path} -> ${response.status}${error}`);
    await sleep(250);
    return { status: response.status, json };
  }
}

const application = (await call("GET", "/applications/@me")).json;
const flags = application.flags ?? 0;
const setFlags = Object.entries(INTENT_FLAGS)
  .filter(([, bit]) => (flags & bit) !== 0)
  .map(([name]) => name);
console.log(`  flags=${flags} [${setFlags.join(", ") || "no intent flag set"}]`);
console.log(`  approximate_guild_count=${application.approximate_guild_count}`);
console.log(`  bot_approximate_guild_count=${application.bot_approximate_guild_count} (undocumented)`);
const botId = application.bot.id;

const guild = (await call("GET", `/guilds/${guildId}`)).json;
const ownerId = guild.owner_id;

console.log("\nGuild member endpoints");
await call("GET", `/guilds/${guildId}/members?limit=1`);
const owner = (await call("GET", `/guilds/${guildId}/members/${ownerId}`)).json;
const prefix = encodeURIComponent(owner.user.username.slice(0, 2));
const search = await call("GET", `/guilds/${guildId}/members/search?query=${prefix}&limit=5`);
console.log(`  search returned ${search.json?.length ?? 0} member(s)`);

console.log("\nThread member endpoints");
const channels = (await call("GET", `/guilds/${guildId}/channels`)).json;
const textChannels = channels.filter((channel) => channel.type === 0);
const parent = textChannels.find((channel) => channel.name === "general") ?? textChannels[0];
const thread = (
  await call("POST", `/channels/${parent.id}/threads`, {
    name: THREAD_NAME,
    type: 11,
    auto_archive_duration: 10080,
  })
).json;
console.log(`  thread ${thread.id} in #${parent.name}`);

await call("GET", `/channels/${thread.id}/thread-members/${botId}`);
await call("GET", `/channels/${thread.id}/thread-members/${ownerId}`);
await call("GET", `/channels/${thread.id}/thread-members`);
await call("PUT", `/channels/${thread.id}/thread-members/${ownerId}`);
const ownerMember = await call(
  "GET",
  `/channels/${thread.id}/thread-members/${ownerId}?with_member=true`,
);
console.log(`  owner thread member: ${JSON.stringify(ownerMember.json)}`);
const threadAfterAdd = (await call("GET", `/channels/${thread.id}`)).json;
console.log(`  member_count after add: ${threadAfterAdd.member_count}`);
const removal = await call("DELETE", `/channels/${thread.id}/thread-members/${ownerId}`);
if (removal.status === 204) {
  await call("GET", `/channels/${thread.id}/thread-members/${ownerId}`);
  const threadAfterRemove = (await call("GET", `/channels/${thread.id}`)).json;
  console.log(`  member_count after remove: ${threadAfterRemove.member_count}`);
}
