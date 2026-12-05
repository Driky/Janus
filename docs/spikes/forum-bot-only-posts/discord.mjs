// Minimal Discord REST client for the forum lock spike. No dependencies:
// Node 22 built-in fetch. Every request is printed as one line and, when
// SPIKE_LOG names a file, appended to it as JSON (request body, status,
// response body), so the finding can quote exact payloads.
import { appendFileSync } from "node:fs";

const API = "https://discord.com/api/v10";
const MIN_GAP_MS = 350; // stays far below the shared 50 requests per second

function requiredEnv(name) {
  const value = process.env[name];
  if (!value) {
    console.error(`${name} is not set`);
    process.exit(2);
  }
  return value;
}

const TOKEN = requiredEnv("DISCORD_BOT_TOKEN");
export const GUILD_ID = requiredEnv("DISCORD_TEST_GUILD_ID");
const LOG_FILE = process.env.SPIKE_LOG;

// Permission bits used by the spike, from
// https://docs.discord.com/developers/topics/permissions
export const P = {
  CREATE_INSTANT_INVITE: 1n << 0n,
  MANAGE_CHANNELS: 1n << 4n,
  MANAGE_GUILD: 1n << 5n,
  ADD_REACTIONS: 1n << 6n,
  VIEW_CHANNEL: 1n << 10n,
  SEND_MESSAGES: 1n << 11n,
  SEND_TTS_MESSAGES: 1n << 12n,
  MANAGE_MESSAGES: 1n << 13n,
  EMBED_LINKS: 1n << 14n,
  ATTACH_FILES: 1n << 15n,
  READ_MESSAGE_HISTORY: 1n << 16n,
  MENTION_EVERYONE: 1n << 17n,
  USE_EXTERNAL_EMOJIS: 1n << 18n,
  MANAGE_ROLES: 1n << 28n,
  MANAGE_WEBHOOKS: 1n << 29n,
  USE_APPLICATION_COMMANDS: 1n << 31n,
  MANAGE_THREADS: 1n << 34n,
  CREATE_PUBLIC_THREADS: 1n << 35n,
  CREATE_PRIVATE_THREADS: 1n << 36n,
  USE_EXTERNAL_STICKERS: 1n << 37n,
  SEND_MESSAGES_IN_THREADS: 1n << 38n,
  SEND_VOICE_MESSAGES: 1n << 46n,
  SEND_POLLS: 1n << 49n,
  USE_EXTERNAL_APPS: 1n << 50n,
  PIN_MESSAGES: 1n << 51n,
  BYPASS_SLOWMODE: 1n << 52n,
};

export function bits(...names) {
  return names.reduce((acc, name) => acc | P[name], 0n);
}

/** Names of the known bits in a bitfield, plus the raw index of unknown ones. */
export function names(value) {
  const field = BigInt(value);
  const known = Object.entries(P)
    .filter(([, bit]) => (field & bit) === bit)
    .map(([name]) => name);
  const knownMask = Object.values(P).reduce((acc, bit) => acc | bit, 0n);
  const unknown = [];
  for (let i = 0n; i < 64n; i++) {
    if ((field & ~knownMask) & (1n << i)) unknown.push(`bit${i}`);
  }
  return [...known, ...unknown];
}

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
let lastRequestAt = 0;

/**
 * Sends one REST request and returns { status, body }. Waits out every 429
 * (global or not) for its retry_after and retries; never throws on a 4xx,
 * since recording refusals is the point of the spike.
 */
export async function api(method, path, body) {
  for (;;) {
    const wait = lastRequestAt + MIN_GAP_MS - Date.now();
    if (wait > 0) await sleep(wait);
    lastRequestAt = Date.now();

    const response = await fetch(`${API}${path}`, {
      method,
      headers: {
        Authorization: `Bot ${TOKEN}`,
        "Content-Type": "application/json",
        "User-Agent": "DiscordBot (spike-lock, 0.1)",
      },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const text = await response.text();
    const parsed = text ? JSON.parse(text) : null;

    if (response.status === 429) {
      const retryAfter = Number(parsed?.retry_after ?? response.headers.get("retry-after") ?? 1);
      const scope = parsed?.global ? "global" : "route";
      console.warn(`429 (${scope}) on ${method} ${path}, waiting ${retryAfter}s`);
      await sleep(Math.ceil(retryAfter * 1000) + 250);
      continue;
    }

    const record = { at: new Date().toISOString(), method, path, request: body ?? null, status: response.status, response: parsed };
    if (LOG_FILE) appendFileSync(LOG_FILE, `${JSON.stringify(record)}\n`);
    return { status: response.status, body: parsed };
  }
}

/** Like api(), but exits the run when the status is not the expected one. */
export async function must(method, path, body, expected = [200, 201, 204]) {
  const result = await api(method, path, body);
  if (!expected.includes(result.status)) {
    console.error(`${method} ${path} -> ${result.status}`, JSON.stringify(result.body));
    process.exit(1);
  }
  return result.body;
}
