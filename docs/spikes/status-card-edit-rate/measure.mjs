#!/usr/bin/env node
// Measures Discord's rate limits on editing a status card in place.
//
//   node measure.mjs text [channelId]   cards in a text channel (default: #general)
//                                       and in a public thread of it
//   node measure.mjs forum              cards as starter messages of forum posts,
//                                       in the forum channel spike-edit-forum
//                                       (created if missing; needs Manage Channels)
//   node measure.mjs many               several busy cards at once: four new posts
//                                       in spike-edit-forum, edited in turn, each
//                                       up to its burst, about 10 edits per second
//
// Needs DISCORD_BOT_TOKEN and DISCORD_TEST_GUILD_ID, nothing else. Every
// response is printed on stdout as one JSON line (time, route, status, the
// X-RateLimit-* headers, and the body of any 429); progress and the summary go
// to stderr. Behind an HTTPS proxy, run Node 22 with NODE_USE_ENV_PROXY=1 (and
// NODE_EXTRA_CA_CERTS if the proxy re-signs TLS).
//
// The script reads the headers to approach each limit and provokes at most two
// 429s per run, on purpose: one past the limit of a card, one on a second card
// of the same channel. It waits out every retry_after, never sends more than
// 10 requests per second, and stops on a global 429 or a third 429.

const API = "https://discord.com/api/v10";
const PREFIX = "spike-edit-";
const MIN_SPACING_MS = 100;
const MAX_429 = 2;
const MARGIN_MS = 250;
const TEXT_CHANNEL = 0;
const PUBLIC_THREAD = 11;
const FORUM_CHANNEL = 15;
const RATE_LIMIT_HEADERS = [
  "x-ratelimit-limit",
  "x-ratelimit-remaining",
  "x-ratelimit-reset-after",
  "x-ratelimit-bucket",
  "x-ratelimit-scope",
  "x-ratelimit-global",
  "retry-after",
];
const NO_MENTIONS = { parse: [] };

const token = requireEnv("DISCORD_BOT_TOKEN");
const guildId = requireEnv("DISCORD_TEST_GUILD_ID");
const startedAt = Date.now();
let nextSlotAt = 0;
let seen429 = 0;
let editNumber = 0;

function requireEnv(name) {
  const value = process.env[name];
  if (!value) {
    process.stderr.write(`${name} is not set\n`);
    process.exit(2);
  }
  return value;
}

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const note = (message) => process.stderr.write(`${message}\n`);
const numberOrNull = (value) => (value === undefined ? null : Number(value));

// One REST call, recorded whatever its outcome. A 429 is waited out here
// (retry_after plus a margin) and returned to the caller, which decides what
// it proves; any other error status stops the run.
// Reserves the next free send slot synchronously, so concurrent callers are
// spaced too.
async function waitForSlot() {
  const now = Date.now();
  const slotAt = Math.max(now, nextSlotAt);
  nextSlotAt = slotAt + MIN_SPACING_MS;
  if (slotAt > now) await sleep(slotAt - now);
  return slotAt;
}

async function call(label, method, route, body) {
  const sentAt = await waitForSlot();
  const response = await fetch(API + route, {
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
  const headers = Object.fromEntries(
    RATE_LIMIT_HEADERS.map((name) => [name, response.headers.get(name)]).filter(
      ([, value]) => value !== null,
    ),
  );
  const record = {
    at: new Date(sentAt).toISOString(),
    t_ms: sentAt - startedAt,
    label,
    method,
    route,
    status: response.status,
    headers,
  };
  if (response.status === 429) record.body = json;
  console.log(JSON.stringify(record));

  if (response.status === 429) await honour429(json, headers);
  else if (!response.ok) {
    throw new Error(`${method} ${route} answered ${response.status}: ${text}`);
  }
  return {
    sentAt,
    status: response.status,
    json,
    bucket: headers["x-ratelimit-bucket"] ?? null,
    limit: numberOrNull(headers["x-ratelimit-limit"]),
    remaining: numberOrNull(headers["x-ratelimit-remaining"]),
    resetAfterMs: Math.ceil(Number(headers["x-ratelimit-reset-after"] ?? 0) * 1000),
    scope: headers["x-ratelimit-scope"] ?? null,
  };
}

async function honour429(body, headers) {
  seen429 += 1;
  const retryAfterS = Number(body?.retry_after ?? headers["retry-after"] ?? 5);
  const waitMs = Math.ceil(retryAfterS * 1000) + MARGIN_MS;
  if (body?.global) {
    note(`global 429: waiting ${waitMs} ms, then stopping`);
    await sleep(waitMs);
    throw new Error("global rate limit reached, run stopped");
  }
  note(`429 #${seen429} (scope ${headers["x-ratelimit-scope"]}): waiting ${waitMs} ms`);
  await sleep(waitMs);
  if (seen429 > MAX_429) throw new Error(`429 number ${seen429} is past the budget, run stopped`);
}

// Provoking a 429 is allowed only while the run's budget lasts.
function assert429Budget(what) {
  if (seen429 >= MAX_429) throw new Error(`no 429 budget left for ${what}, run stopped`);
}

function editCard(label, card) {
  editNumber += 1;
  const content = `${PREFIX}${card.name}: prototype status card, edit ${editNumber} at ${new Date().toISOString()}`;
  return call(label, "PATCH", `/channels/${card.channelId}/messages/${card.messageId}`, {
    content,
    allowed_mentions: NO_MENTIONS,
  });
}

function postMessage(label, channelId, content) {
  return call(label, "POST", `/channels/${channelId}/messages`, {
    content,
    allowed_mentions: NO_MENTIONS,
  });
}

const waitForReset = (response) => sleep(response.resetAfterMs + MARGIN_MS);

// Edits the card until the headers say the bucket is empty.
async function drain(label, card) {
  let response = await editCard(label, card);
  const first = response;
  let edits = 1;
  while (response.status !== 429 && response.remaining > 0) {
    response = await editCard(label, card);
    edits += 1;
  }
  return { first, last: response, edits };
}

// Remaining 0 can still leave part of a request's worth of room, so the
// over-limit edit is repeated, at most three times, until Discord refuses it.
const OVER_LIMIT_TRIES = 3;
async function editUntil429(label, card) {
  let response;
  for (let tries = 0; tries < OVER_LIMIT_TRIES; tries += 1) {
    response = await editCard(label, card);
    if (response.status === 429) break;
  }
  return response;
}

// How much Reset-After grows per edit, net of the time that passed: the
// time one request adds to the bucket, so the bucket refills one request
// per that many milliseconds.
function refillMsPerEdit(first, last, edits) {
  if (edits < 2) return null;
  const grown = last.resetAfterMs - first.resetAfterMs + (last.sentAt - first.sentAt);
  return Math.round(grown / (edits - 1));
}

// Bucket size and refill: drain a fresh bucket, then (when provoking) edit
// past the limit until the deliberate 429, then edit again once its
// retry_after has passed.
async function measureBucket(card, { provoke }) {
  const { first, last, edits } = await drain(`bucket:${card.name}`, card);
  let overLimit = null;
  let afterRetry = last;
  if (provoke) {
    assert429Budget("the over-limit edit");
    overLimit = await editUntil429(`bucket-over-limit:${card.name}`, card);
    afterRetry = await editCard(`bucket-after-retry:${card.name}`, card);
  }
  await waitForReset(afterRetry);
  return {
    card: card.name,
    bucket: first.bucket,
    limit: first.limit,
    firstResetAfterMs: first.resetAfterMs,
    lastResetAfterMs: last.resetAfterMs,
    refillMsPerEdit: refillMsPerEdit(first, last, edits),
    editsUntilRemainingZero: edits,
    overLimit: overLimit && {
      status: overLimit.status,
      scope: overLimit.scope,
      resetAfterMs: overLimit.resetAfterMs,
      retryAfterMs: overLimit.json && Math.round(overLimit.json.retry_after * 1000),
    },
    afterRetry: provoke ? { status: afterRetry.status, remaining: afterRetry.remaining } : null,
  };
}

// Per message or per channel: alternate edits on two cards of one channel
// until the headers say empty, then edit the second card once more.
async function measureTwoCards(cardA, cardB) {
  const sequence = [];
  let response;
  let turn = 0;
  do {
    const card = turn % 2 === 0 ? cardA : cardB;
    response = await editCard(`two-cards:${card.name}`, card);
    sequence.push({ card: card.name, bucket: response.bucket, remaining: response.remaining });
    turn += 1;
  } while (response.status !== 429 && response.remaining > 0);
  assert429Budget("the second card's over-limit edit");
  const secondCard = await editUntil429(`two-cards-over-limit:${cardB.name}`, cardB);
  await waitForReset(secondCard.status === 429 ? response : secondCard);
  return {
    sequence,
    sameBucketHash: new Set(sequence.map((entry) => entry.bucket)).size === 1,
    secondCardAfterEmpty: { status: secondCard.status, scope: secondCard.scope },
  };
}

// Shared with sending: two edits, one message sent in the same channel, one
// more edit. A shared bucket would show a gap of two in the edit counter.
async function measureSendShared(card) {
  const editOne = await editCard(`send-shared:${card.name}`, card);
  const editTwo = await editCard(`send-shared:${card.name}`, card);
  const sent = await postMessage(
    `send-shared-post:${card.name}`,
    card.channelId,
    `${PREFIX}${card.name}: message sent between two edits of the card`,
  );
  const editThree = await editCard(`send-shared:${card.name}`, card);
  const read = await call(
    `read-card:${card.name}`,
    "GET",
    `/channels/${card.channelId}/messages/${card.messageId}`,
  );
  await waitForReset(editThree);
  await waitForReset(sent);
  return {
    editBucket: editOne.bucket,
    editRemaining: [editOne.remaining, editTwo.remaining, editThree.remaining],
    send: { bucket: sent.bucket, limit: sent.limit, remaining: sent.remaining },
    read: { bucket: read.bucket, limit: read.limit, remaining: read.remaining },
  };
}

// Per channel: empty the first card's bucket, then edit a card that lives in
// another channel (a thread, or another forum post).
async function measureOtherChannel(card, otherCard) {
  const { last } = await drain(`other-channel-drain:${card.name}`, card);
  const other = await editCard(`other-channel:${otherCard.name}`, otherCard);
  await waitForReset(last);
  await waitForReset(other);
  return {
    drainedBucket: last.bucket,
    otherBucket: other.bucket,
    otherStatus: other.status,
    otherRemaining: other.remaining,
    otherLimit: other.limit,
  };
}

// Sustained rate: edit at a fixed interval for a number of edits and record
// the lowest remaining value; stops early, without a 429, if it reaches 0.
// Starts on a full bucket.
async function measurePace(card, intervalMs, edits) {
  let lowest = Infinity;
  let last;
  let done = 0;
  for (; done < edits; done += 1) {
    const startedEditAt = Date.now();
    last = await editCard(`pace-${intervalMs}ms:${card.name}`, card);
    lowest = Math.min(lowest, last.remaining);
    if (last.status === 429 || last.remaining === 0) {
      done += 1;
      break;
    }
    await sleep(Math.max(0, intervalMs - (Date.now() - startedEditAt)));
  }
  await waitForReset(last);
  return { intervalMs, editsSent: done, lowestRemaining: lowest, reachedEmpty: lowest === 0 };
}

async function guildChannels() {
  return (await call("list-channels", "GET", `/guilds/${guildId}/channels`)).json;
}

async function postCard(channelId, name) {
  const sent = await postMessage(
    `create-card:${name}`,
    channelId,
    `${PREFIX}${name}: prototype status card, not edited yet`,
  );
  return { name, channelId, messageId: sent.json.id };
}

async function setUpText(channelArgument) {
  const channelId =
    channelArgument ??
    (await guildChannels()).find((channel) => channel.type === TEXT_CHANNEL && channel.name === "general")
      ?.id;
  if (!channelId) throw new Error("no #general text channel found; pass a channel id");
  const cardA = await postCard(channelId, "text-card-a");
  const cardB = await postCard(channelId, "text-card-b");
  const thread = await call("create-thread", "POST", `/channels/${channelId}/threads`, {
    name: `${PREFIX}thread`,
    type: PUBLIC_THREAD,
    auto_archive_duration: 10080,
  });
  const threadCard = await postCard(thread.json.id, "thread-card");
  return { cardA, cardB, otherCard: threadCard };
}

async function findOrCreateForum() {
  const channels = await guildChannels();
  const forum = channels.find((channel) => channel.type === FORUM_CHANNEL && channel.name === `${PREFIX}forum`);
  if (forum) return forum;
  return (
    await call("create-forum", "POST", `/guilds/${guildId}/channels`, {
      name: `${PREFIX}forum`,
      type: FORUM_CHANNEL,
      topic: "Rate-limit spike: forum posts whose starter message is edited like a status card",
    })
  ).json;
}

async function createPost(forumId, name) {
  const post = await call(`create-post:${name}`, "POST", `/channels/${forumId}/threads`, {
    name: `${PREFIX}${name}`,
    auto_archive_duration: 10080,
    message: { content: `${PREFIX}${name}: prototype status card, not edited yet`, allowed_mentions: NO_MENTIONS },
  });
  // A forum post's starter message has the id of the post itself.
  return { name: `${name}-starter`, channelId: post.json.id, messageId: post.json.id };
}

async function setUpForum() {
  const forum = await findOrCreateForum();
  const cardA = await createPost(forum.id, "post-a");
  const cardB = await postCard(cardA.channelId, "post-a-reply-card");
  const otherCard = await createPost(forum.id, "post-b");
  return { forumId: forum.id, cardA, cardB, otherCard };
}

// Several busy cards at once: one card per post, each edited five times in a
// row, all cards at the same time, so each one spends its burst while the
// bot as a whole sends about 10 edits per second.
const BUSY_CARDS = 4;
async function measureSeveralCards() {
  const forum = await findOrCreateForum();
  const { threads } = (await call("list-active-threads", "GET", `/guilds/${guildId}/threads/active`)).json;
  const cards = [];
  for (let index = 1; index <= BUSY_CARDS; index += 1) {
    const name = `busy-post-${index}`;
    const existing = threads.find((thread) => thread.parent_id === forum.id && thread.name === `${PREFIX}${name}`);
    cards.push(
      existing
        ? { name: `${name}-starter`, channelId: existing.id, messageId: existing.id }
        : await createPost(forum.id, name),
    );
  }
  const probe = await editCard(`probe:${cards[0].name}`, cards[0]);
  await waitForReset(probe);
  const firstEditAt = Date.now();
  const lastResponses = new Map();
  const statuses = [];
  const editFiveTimes = async (card) => {
    for (let edit = 0; edit < 5; edit += 1) {
      const response = await editCard(`several-cards:${card.name}`, card);
      lastResponses.set(card.name, response);
      statuses.push(response.status);
    }
  };
  await Promise.all(cards.map(editFiveTimes));
  const elapsedMs = Date.now() - firstEditAt;
  return {
    forumId: forum.id,
    edits: statuses.length,
    elapsedMs,
    editsPerSecond: Number(((statuses.length * 1000) / elapsedMs).toFixed(1)),
    statuses: [...new Set(statuses)],
    perCard: [...lastResponses].map(([name, response]) => ({
      name,
      channelId: cards.find((card) => card.name === name).channelId,
      bucket: response.bucket,
      remaining: response.remaining,
    })),
  };
}

async function runSuite({ cardA, cardB, otherCard }) {
  const probe = await editCard(`probe:${cardA.name}`, cardA);
  await waitForReset(probe);
  const summary = {};
  summary.bucket = await measureBucket(cardA, { provoke: true });
  summary.twoCards = await measureTwoCards(cardA, cardB);
  summary.sendShared = await measureSendShared(cardA);
  summary.otherChannel = await measureOtherChannel(cardA, otherCard);
  summary.otherChannelBucket = await measureBucket(otherCard, { provoke: false });
  const { limit, refillMsPerEdit: refillMs } = summary.bucket;
  summary.paceAtRefill = await measurePace(cardA, refillMs, 4 * limit);
  summary.paceFasterThanRefill = await measurePace(cardA, Math.round(0.8 * refillMs), 5 * limit);
  return summary;
}

async function main() {
  const [mode, channelArgument] = process.argv.slice(2);
  if (mode === "many") {
    const summary = await measureSeveralCards();
    note(JSON.stringify({ mode, summary, deliberate429: seen429 }, null, 2));
    return;
  }
  let setup;
  if (mode === "text") setup = await setUpText(channelArgument);
  else if (mode === "forum") setup = await setUpForum();
  else {
    note("usage: node measure.mjs text [channelId] | forum | many");
    process.exit(2);
  }
  note(`cards: ${JSON.stringify(setup)}`);
  const summary = await runSuite(setup);
  note(JSON.stringify({ mode, setup, summary, deliberate429: seen429 }, null, 2));
}

main().catch((error) => {
  note(`stopped: ${error.message}`);
  process.exit(1);
});
