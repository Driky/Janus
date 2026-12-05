// Minimal Discord REST client for the spike: no dependencies, Node 22.
// Reads DISCORD_BOT_TOKEN and DISCORD_TEST_GUILD_ID from the environment.
// Honours 429 responses (waits retry_after, longer on a global limit) and
// spaces requests so the shared token stays far below the global limit.

const API = 'https://discord.com/api/v10';
const MIN_GAP_MS = 400;

export const BOT_USER_ID = '1578564390074974320';
export const guildId = requireEnv('DISCORD_TEST_GUILD_ID');
const token = requireEnv('DISCORD_BOT_TOKEN');

let lastRequestAt = 0;

function requireEnv(name) {
  const value = process.env[name];
  if (!value) {
    console.error(`${name} is not set`);
    process.exit(2);
  }
  return value;
}

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

// Sends one request and returns { status, body, headers }. Never throws on an
// HTTP error status: the spike records refusals as evidence.
export async function discord(method, path, payload) {
  for (;;) {
    const wait = lastRequestAt + MIN_GAP_MS - Date.now();
    if (wait > 0) await sleep(wait);
    lastRequestAt = Date.now();

    const init = { method, headers: { Authorization: `Bot ${token}` } };
    if (payload !== undefined) {
      init.headers['Content-Type'] = 'application/json';
      init.body = JSON.stringify(payload);
    }
    const response = await fetch(`${API}${path}`, init);
    const text = await response.text();
    const body = text ? JSON.parse(text) : null;

    if (response.status === 429) {
      const retryAfterMs = Math.ceil((body?.retry_after ?? 1) * 1000);
      const pauseMs = body?.global ? Math.max(retryAfterMs, 60_000) : retryAfterMs;
      console.error(`429 on ${method} ${path}, waiting ${pauseMs} ms (global: ${Boolean(body?.global)})`);
      await sleep(pauseMs);
      continue;
    }
    return { status: response.status, body, headers: Object.fromEntries(response.headers) };
  }
}

// Same as discord(), but exits on any non-2xx status: for setup steps whose
// failure leaves nothing meaningful to observe.
export async function discordOk(method, path, payload) {
  const result = await discord(method, path, payload);
  if (result.status >= 300) {
    console.error(`${method} ${path} failed with ${result.status}: ${JSON.stringify(result.body)}`);
    process.exit(1);
  }
  return result.body;
}
