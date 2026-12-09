#!/usr/bin/env node
// Prototype for the modal user-picker spike: can the expense form's
// "shared by" field be a user picker inside a Discord modal?
//
// Usage (Node 22 or later, no dependencies):
//   DISCORD_BOT_TOKEN=... DISCORD_TEST_GUILD_ID=... node spike-modal.mjs register
//   DISCORD_BOT_TOKEN=... DISCORD_TEST_GUILD_ID=... node spike-modal.mjs listen
//   DISCORD_BOT_TOKEN=... DISCORD_TEST_GUILD_ID=... node spike-modal.mjs delete
//
// `register` creates one guild command named `spike-modal` with POST (never
// PUT, so other commands survive). `listen` opens a gateway session (intents
// 0: interactions arrive without any intent), answers `/spike-modal` with a
// modal, and answers each modal submit with an ephemeral echo of the values.
// Every interaction, callback attempt and response is appended as one JSON
// line to SPIKE_MODAL_LOG (default ~/spike-modal-log/events.jsonl), outside
// the repository. `delete` removes the `spike-modal` command only.

import { appendFileSync, mkdirSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join } from "node:path";

const API = "https://discord.com/api/v10";
const COMMAND_NAME = "spike-modal";
const MODAL_PREFIX = "spike-modal";
const TOKEN = requireEnv("DISCORD_BOT_TOKEN");
const GUILD_ID = requireEnv("DISCORD_TEST_GUILD_ID");
const LOG_PATH =
  process.env.SPIKE_MODAL_LOG ?? join(homedir(), "spike-modal-log", "events.jsonl");
// Optional: a forum post (thread ID) the ephemeral reply suggests trying next,
// to compare a forum post with a text channel.
const HINT_CHANNEL_ID = process.env.SPIKE_MODAL_HINT_CHANNEL;
// Discord's own system account: a real user who is never a member of the
// test guild, used to see what a user select does with a non-member default.
const NON_MEMBER_USER_ID = "643945264868098049";

const InteractionType = { APPLICATION_COMMAND: 2, MODAL_SUBMIT: 5 };
const Callback = { CHANNEL_MESSAGE: 4, MODAL: 9 };
const Component = {
  ACTION_ROW: 1,
  STRING_SELECT: 3,
  TEXT_INPUT: 4,
  USER_SELECT: 5,
  ROLE_SELECT: 6,
  MENTIONABLE_SELECT: 7,
  CHANNEL_SELECT: 8,
  TEXT_DISPLAY: 10,
  LABEL: 18,
  RADIO_GROUP: 21,
  CHECKBOX_GROUP: 22,
};
const EPHEMERAL = 1 << 6;

function requireEnv(name) {
  const value = process.env[name];
  if (!value) {
    console.error(`${name} is not set`);
    process.exit(2);
  }
  return value;
}

function log(kind, data) {
  const line = JSON.stringify({ at: new Date().toISOString(), kind, ...data });
  appendFileSync(LOG_PATH, `${line}\n`);
}

function say(message) {
  console.log(`${new Date().toISOString()} ${message}`);
}

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

// One REST call. Honours 429 by waiting `retry_after`, and stops everything on
// a global rate limit, as the shared-token rules require.
async function rest(method, path, body, { auth = true } = {}) {
  for (;;) {
    const headers = { "Content-Type": "application/json" };
    if (auth) headers.Authorization = `Bot ${TOKEN}`;
    const response = await fetch(`${API}${path}`, {
      method,
      headers,
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const text = await response.text();
    const json = text ? safeJson(text) : null;
    if (response.status === 429) {
      const waitSeconds = Number(json?.retry_after ?? response.headers.get("retry-after") ?? 5);
      say(`429 on ${method} ${path}, global=${json?.global === true}, waiting ${waitSeconds}s`);
      await sleep(waitSeconds * 1000 + 250);
      continue;
    }
    return { status: response.status, json, text };
  }
}

function safeJson(text) {
  try {
    return JSON.parse(text);
  } catch {
    return text;
  }
}

// ---------------------------------------------------------------------------
// Commands

const COMMAND = {
  name: COMMAND_NAME,
  description: "Spike: user pickers and dropdowns in a pop-up form",
  type: 1,
  options: [
    {
      type: 3,
      name: "variant",
      description: "Which modal to open (default: shared-by)",
      required: false,
      choices: [
        { name: "shared-by: user select, string select, checkboxes", value: "shared-by" },
        { name: "other-selects: mentionable, role, channel, 25 options", value: "other-selects" },
        { name: "edge: non-member default, single pick, radio group", value: "edge" },
      ],
    },
  ],
};

async function applicationId() {
  const me = await rest("GET", "/oauth2/applications/@me");
  if (me.status !== 200) throw new Error(`GET /oauth2/applications/@me: ${me.status} ${me.text}`);
  return me.json.id;
}

async function findCommand(appId) {
  const list = await rest("GET", `/applications/${appId}/guilds/${GUILD_ID}/commands`);
  if (list.status !== 200) throw new Error(`list commands: ${list.status} ${list.text}`);
  return list.json.find((command) => command.name === COMMAND_NAME);
}

async function register() {
  const appId = await applicationId();
  const existing = await findCommand(appId);
  if (existing) {
    say(`command already registered: ${existing.id}`);
    return;
  }
  const created = await rest("POST", `/applications/${appId}/guilds/${GUILD_ID}/commands`, COMMAND);
  log("command-created", { status: created.status, body: created.json });
  say(`POST command: ${created.status} ${created.text}`);
}

async function unregister() {
  const appId = await applicationId();
  const existing = await findCommand(appId);
  if (!existing) {
    say("no spike-modal command to delete");
    return;
  }
  const deleted = await rest("DELETE", `/applications/${appId}/guilds/${GUILD_ID}/commands/${existing.id}`);
  log("command-deleted", { status: deleted.status, id: existing.id });
  say(`DELETE command ${existing.id}: ${deleted.status}`);
}

// ---------------------------------------------------------------------------
// Modal builders

const label = (text, component, description) => ({
  type: Component.LABEL,
  label: text,
  ...(description ? { description } : {}),
  component,
});

const userDefault = (id) => ({ id, type: "user" });

// The simulated event roster: the person who ran the command, the bot, a
// web-only Person and a plus-one. Only the first two are Discord members,
// which is the point: a user select cannot offer the last two.
function roster(invoker, botId) {
  return [
    { value: `discord:${invoker.id}`, label: invoker.name, description: "Discord member (you)" },
    { value: `discord:${botId}`, label: "Janus dev (bot)", description: "Discord member" },
    { value: "guest:sam", label: "Sam", description: "Web-only Person, not on Discord" },
    { value: `plus-one:${invoker.id}:1`, label: `${invoker.name} +1`, description: "Plus-one of yours" },
  ];
}

function amountInput() {
  return label(
    "Amount",
    { type: Component.TEXT_INPUT, custom_id: "amount", style: 1, placeholder: "42.50", max_length: 12 },
    "Short text input; the bot parses and validates it.",
  );
}

function sharedByVariant(context) {
  const people = roster(context.invoker, context.botId);
  return {
    title: "Spike: shared by",
    components: [
      amountInput(),
      label(
        "Shared by (user select)",
        {
          type: Component.USER_SELECT,
          custom_id: "shared_by_users",
          min_values: 1,
          max_values: 25,
          default_values: [userDefault(context.invoker.id), userDefault(context.botId)],
          placeholder: "Search server members",
        },
        "Pre-filled with you and the bot via default_values.",
      ),
      label(
        "Shared by (participant list)",
        {
          type: Component.STRING_SELECT,
          custom_id: "shared_by_list",
          min_values: 1,
          max_values: people.length,
          options: people.map((person) => ({ ...person, default: true })),
        },
        "String select of the event roster, all selected by default.",
      ),
      label(
        "Shared by (checkboxes)",
        {
          type: Component.CHECKBOX_GROUP,
          custom_id: "shared_by_checkboxes",
          min_values: 1,
          options: people.map((person) => ({ ...person, default: true })),
        },
        "Checkbox group of the same roster (10 options at most).",
      ),
      label(
        "Paid by",
        {
          type: Component.USER_SELECT,
          custom_id: "paid_by",
          max_values: 1,
          default_values: [userDefault(context.invoker.id)],
        },
        "Single user select, pre-filled with you.",
      ),
    ],
  };
}

function otherSelectsVariant(context) {
  const manyOptions = Array.from({ length: 25 }, (_, index) => ({
    label: `Participant ${index + 1}`,
    value: `person:${index + 1}`,
  }));
  return {
    title: "Spike: other selects",
    components: [
      label(
        "Mentionable select",
        {
          type: Component.MENTIONABLE_SELECT,
          custom_id: "mentionable",
          required: false,
          min_values: 0,
          max_values: 25,
          default_values: [userDefault(context.invoker.id)],
        },
        "Users and roles; optional (required false, min_values 0).",
      ),
      label(
        "Role select",
        { type: Component.ROLE_SELECT, custom_id: "role", required: false, min_values: 0, max_values: 5 },
        "Optional role select.",
      ),
      label(
        "Channel select",
        {
          type: Component.CHANNEL_SELECT,
          custom_id: "channel",
          channel_types: [0, 11, 15],
          required: false,
          min_values: 0,
          max_values: 1,
        },
        "Text channels, public threads and forums only.",
      ),
      label(
        "Optional user select",
        { type: Component.USER_SELECT, custom_id: "optional_users", required: false, min_values: 0, max_values: 25 },
        "No default; may be left empty.",
      ),
      label(
        "String select with 25 options",
        { type: Component.STRING_SELECT, custom_id: "many", min_values: 1, max_values: 25, options: manyOptions },
        "The documented maximum number of options.",
      ),
    ],
  };
}

function edgeVariant(context) {
  return {
    title: "Spike: edge cases",
    components: [
      {
        type: Component.TEXT_DISPLAY,
        content:
          "The first picker is pre-filled with you, the bot and a user who is **not** a member of this server. Keep or remove them, then submit.",
      },
      label(
        "Shared by (non-member default)",
        {
          type: Component.USER_SELECT,
          custom_id: "shared_by_with_outsider",
          min_values: 1,
          max_values: 25,
          default_values: [
            userDefault(context.invoker.id),
            userDefault(context.botId),
            userDefault(NON_MEMBER_USER_ID),
          ],
        },
        "default_values includes Discord's system account.",
      ),
      label(
        "Split method",
        {
          type: Component.RADIO_GROUP,
          custom_id: "split_method",
          options: [
            { value: "equal", label: "Equal", default: true },
            { value: "shares", label: "By shares" },
            { value: "exact", label: "Exact amounts" },
          ],
        },
        "Radio group, a candidate for the expense form.",
      ),
      label(
        "What for",
        { type: Component.TEXT_INPUT, custom_id: "what_for", style: 1, required: false, max_length: 100 },
        "Optional short text.",
      ),
      label(
        "Exactly one user",
        { type: Component.USER_SELECT, custom_id: "one_user", min_values: 1, max_values: 1 },
        "Required single pick with no default.",
      ),
    ],
  };
}

const VARIANTS = {
  "shared-by": sharedByVariant,
  "other-selects": otherSelectsVariant,
  edge: edgeVariant,
};

// Each probe breaks exactly one documented modal rule. Discord should answer
// the callback with HTTP 400 and leave the interaction unanswered, so the real
// modal can still be sent afterwards. They run once per listener process.
function probes(context) {
  const user = (extra) => label("Probe", { type: Component.USER_SELECT, custom_id: "probe", ...extra });
  const options = (count) =>
    Array.from({ length: count }, (_, index) => ({ label: `Option ${index + 1}`, value: `o${index + 1}` }));
  return {
    "six-top-level-components": Array.from({ length: 6 }, (_, index) =>
      label(`Probe ${index + 1}`, { type: Component.USER_SELECT, custom_id: `probe_${index}` }),
    ),
    "default-values-above-max": [
      user({
        max_values: 2,
        default_values: [userDefault(context.invoker.id), userDefault(context.botId), userDefault(NON_MEMBER_USER_ID)],
      }),
    ],
    "disabled-select": [user({ disabled: true })],
    "user-select-in-action-row": [
      { type: Component.ACTION_ROW, components: [{ type: Component.USER_SELECT, custom_id: "probe" }] },
    ],
    "string-select-26-options": [
      label("Probe", { type: Component.STRING_SELECT, custom_id: "probe", options: options(26) }),
    ],
    "select-max-values-26": [user({ max_values: 26 })],
    "required-with-min-values-0": [user({ required: true, min_values: 0 })],
    "checkbox-group-11-options": [
      label("Probe", { type: Component.CHECKBOX_GROUP, custom_id: "probe", options: options(11) }),
    ],
    "label-text-46-chars": [
      label("x".repeat(46), { type: Component.USER_SELECT, custom_id: "probe" }),
    ],
  };
}

// ---------------------------------------------------------------------------
// Interaction handling

const probesDone = new Set();
let submissionCount = 0;

async function callback(interaction, body) {
  const path = `/interactions/${interaction.id}/${interaction.token}/callback`;
  const response = await rest("POST", path, body, { auth: false });
  return { status: response.status, body: response.json };
}

function invokerOf(interaction) {
  const user = interaction.member?.user ?? interaction.user;
  const name = interaction.member?.nick ?? user.global_name ?? user.username;
  return { id: user.id, name };
}

async function runProbes(interaction, context, modalId) {
  // Sequential on purpose: the callback endpoint answers concurrent calls for
  // one interaction with 429, and every 429 counts against the shared token.
  // The whole run must still fit in the 3 second callback window.
  const pending = Object.entries(probes(context)).filter(([name]) => !probesDone.has(name));
  for (const [name, components] of pending) {
    const body = { type: Callback.MODAL, data: { custom_id: `${modalId}:probe:${name}`, title: "Spike probe", components } };
    const result = await callback(interaction, body);
    probesDone.add(name);
    log("probe", { name, sent: body, ...result });
    say(`probe ${name}: ${result.status}`);
    if (result.status >= 200 && result.status < 300) return true;
  }
  return false;
}

// Indices of top-level components named in a 400 error, such as
// `data.components.2.component.default_values`.
function rejectedIndices(errorBody) {
  const indices = errorBody?.errors?.data?.components;
  if (!indices || typeof indices !== "object") return [];
  return Object.keys(indices).filter((key) => /^\d+$/.test(key)).map(Number);
}

async function openModal(interaction) {
  const variantName =
    interaction.data.options?.find((option) => option.name === "variant")?.value ?? "shared-by";
  const context = { invoker: invokerOf(interaction), botId: interaction.application_id, variant: variantName };
  const modalId = `${MODAL_PREFIX}:${variantName}`;
  say(`/spike-modal variant=${variantName} by ${context.invoker.id} in channel ${interaction.channel?.id} (type ${interaction.channel?.type})`);

  if (await runProbes(interaction, context, modalId)) {
    say("a probe modal was accepted, so it is the one on screen");
    return;
  }

  const modal = VARIANTS[variantName](context);
  let components = modal.components;
  const dropped = [];
  for (let attempt = 1; attempt <= 4 && components.length > 0; attempt += 1) {
    const body = {
      type: Callback.MODAL,
      data: { custom_id: `${modalId}:attempt${attempt}`, title: modal.title, components },
    };
    const result = await callback(interaction, body);
    log("modal-callback", { variant: variantName, attempt, sent: body, ...result });
    say(`modal ${variantName} attempt ${attempt}: ${result.status}${result.status === 400 ? ` ${JSON.stringify(result.body)}` : ""}`);
    if (result.status !== 400) return;
    const rejected = rejectedIndices(result.body);
    if (rejected.length === 0) {
      // Rejected without a component path: fall back to the smallest useful modal.
      dropped.push("all but the first two components");
      components = components.slice(0, 2);
      continue;
    }
    dropped.push(...rejected.map((index) => components[index].label ?? `component ${index}`));
    components = components.filter((_, index) => !rejected.includes(index));
  }
  say(`variant ${variantName} could not be shown; dropped: ${dropped.join(", ")}`);
}

function describeSubmitted(component, resolved, participants) {
  const inner = component.type === Component.LABEL ? component.component : component;
  if (!inner?.custom_id) return null;
  if (inner.type === Component.TEXT_INPUT) return `\`${inner.custom_id}\` (text input): "${inner.value}"`;
  if (inner.type === Component.RADIO_GROUP) return `\`${inner.custom_id}\` (radio group): ${inner.value}`;
  const values = inner.values ?? [];
  const isEntitySelect = [Component.USER_SELECT, Component.MENTIONABLE_SELECT].includes(inner.type);
  const shown = values.map((value) => {
    if (!isEntitySelect) return value;
    if (resolved?.roles?.[value]) return `role ${resolved.roles[value].name}`;
    const userName = resolved?.users?.[value]?.username ?? "unknown user";
    const member = resolved?.members?.[value] ? "member" : "not a member";
    const roster = participants.has(value) ? "participant" : "NOT a participant, the bot would reject";
    return `<@${value}> (${userName}, ${member}, ${roster})`;
  });
  return `\`${inner.custom_id}\` (type ${inner.type}): ${values.length} value(s) ${shown.join(", ") || "none"}`;
}

async function answerSubmit(interaction) {
  submissionCount += 1;
  const data = interaction.data;
  log("modal-submit", { number: submissionCount, interaction });
  say(`SUBMISSION #${submissionCount} ${data.custom_id} in channel ${interaction.channel?.id}`);
  const invoker = invokerOf(interaction);
  const participants = new Set([invoker.id, interaction.application_id]);
  const lines = data.components
    .map((component) => describeSubmitted(component, data.resolved, participants))
    .filter(Boolean);
  const content = [
    `Spike modal \`${data.custom_id}\` received (submission #${submissionCount}). Values:`,
    ...lines.map((line) => `- ${line}`),
    "Thanks, the full payload is logged.",
  ];
  if (HINT_CHANNEL_ID && interaction.channel?.id !== HINT_CHANNEL_ID) {
    content.push(`Optional: run \`/spike-modal\` once more in the forum post <#${HINT_CHANNEL_ID}> to compare.`);
  }
  const result = await callback(interaction, {
    type: Callback.CHANNEL_MESSAGE,
    data: { content: content.join("\n").slice(0, 2000), flags: EPHEMERAL, allowed_mentions: { parse: [] } },
  });
  log("submit-reply", { number: submissionCount, ...result });
  say(`submit reply: ${result.status}${result.status >= 300 ? ` ${JSON.stringify(result.body)}` : ""}`);
}

async function onInteraction(interaction) {
  log("interaction", { type: interaction.type, id: interaction.id, data: interaction.data, channel: interaction.channel });
  if (interaction.guild_id !== GUILD_ID) return;
  if (interaction.type === InteractionType.APPLICATION_COMMAND && interaction.data.name === COMMAND_NAME) {
    await openModal(interaction);
  } else if (interaction.type === InteractionType.MODAL_SUBMIT && interaction.data.custom_id.startsWith(MODAL_PREFIX)) {
    await answerSubmit(interaction);
  }
}

// ---------------------------------------------------------------------------
// Gateway: identify, heartbeat, resume

const FATAL_CLOSE_CODES = new Set([4004, 4010, 4011, 4012, 4013, 4014]);

function listen() {
  const session = { id: null, resumeUrl: null, seq: null };
  let socket;
  let heartbeatTimer;
  let acked = true;

  const send = (op, d) => socket.send(JSON.stringify({ op, d }));

  const connect = (resume) => {
    const base = resume && session.resumeUrl ? session.resumeUrl : "wss://gateway.discord.gg";
    socket = new WebSocket(`${base}/?v=10&encoding=json`);
    socket.onmessage = (event) => onFrame(JSON.parse(String(event.data)), resume);
    socket.onclose = (event) => {
      clearInterval(heartbeatTimer);
      say(`gateway closed ${event.code} ${event.reason}`);
      log("gateway-close", { code: event.code, reason: event.reason });
      if (FATAL_CLOSE_CODES.has(event.code)) process.exit(1);
      setTimeout(() => connect(session.id !== null), 2000);
    };
    socket.onerror = (event) => say(`gateway error ${event.message ?? ""}`);
  };

  const beat = () => {
    if (!acked) {
      say("heartbeat not acknowledged, reconnecting");
      socket.close(4000, "zombie");
      return;
    }
    acked = false;
    send(1, session.seq);
  };

  const onFrame = (frame, resume) => {
    if (frame.s !== null && frame.s !== undefined) session.seq = frame.s;
    switch (frame.op) {
      case 10: {
        const interval = frame.d.heartbeat_interval;
        acked = true;
        setTimeout(beat, Math.floor(interval * Math.random()));
        heartbeatTimer = setInterval(beat, interval);
        if (resume && session.id) {
          send(6, { token: TOKEN, session_id: session.id, seq: session.seq });
        } else {
          send(2, { token: TOKEN, intents: 0, properties: { os: "linux", browser: "janus-spike", device: "janus-spike" } });
        }
        break;
      }
      case 11:
        acked = true;
        break;
      case 1:
        send(1, session.seq);
        break;
      case 7:
        say("gateway asked to reconnect");
        socket.close(4000, "reconnect");
        break;
      case 9:
        say(`invalid session, resumable=${frame.d}`);
        if (!frame.d) session.id = null;
        setTimeout(() => socket.close(4000, "invalid session"), 1000 + Math.random() * 4000);
        break;
      case 0:
        if (frame.t === "READY") {
          session.id = frame.d.session_id;
          session.resumeUrl = frame.d.resume_gateway_url;
          say(`READY as ${frame.d.user.username}, session ${session.id}`);
        } else if (frame.t === "RESUMED") {
          say("RESUMED");
        } else if (frame.t === "INTERACTION_CREATE") {
          onInteraction(frame.d).catch((error) => {
            say(`interaction handler failed: ${error.stack}`);
            log("handler-error", { message: String(error.stack) });
          });
        }
        break;
      default:
        break;
    }
  };

  connect(false);
}

// ---------------------------------------------------------------------------

mkdirSync(dirname(LOG_PATH), { recursive: true });
const action = process.argv[2];
const actions = { register, delete: unregister, listen: async () => listen() };
if (!actions[action]) {
  console.error("usage: node spike-modal.mjs register|listen|delete");
  process.exit(2);
}
await actions[action]();
