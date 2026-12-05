// Runs each way of making a member follow a post in its own fresh post, then
// records whether the member became a thread member and which messages the
// post holds afterwards (system lines included).
//
// Usage: node run-experiments.mjs <forum|thread> <target-user-id> [experiment ...]
//   forum:  posts in the forum channel "spike-follow-forum" (created if missing,
//           needs Manage Channels)
//   thread: public threads in the guild's "general" text channel
// With no experiment names, runs every experiment for that context.
// Prints one JSON record per experiment on stdout.
import { BOT_USER_ID, discord, discordOk, guildId } from './discord.mjs';

const FORUM_NAME = 'spike-follow-forum';
const TEXT_CHANNEL_NAME = 'general';
const GUILD_FORUM = 15;
const PUBLIC_THREAD = 11;
const SUPPRESS_NOTIFICATIONS = 1 << 12;
const IS_COMPONENTS_V2 = 1 << 15;
const TEXT_DISPLAY = 10;
const SETTLE_MS = 2500;

const [context, userId, ...only] = process.argv.slice(2);
if (!['forum', 'thread'].includes(context) || !/^\d+$/.test(userId ?? '')) {
  console.error('usage: node run-experiments.mjs <forum|thread> <target-user-id> [experiment ...]');
  process.exit(2);
}

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const mention = `<@${userId}>`;

// Each experiment receives a fresh post (bot-authored, neutral first message,
// target user not a member) and returns the steps it took.
const EXPERIMENTS = {
  async addThreadMember(post) {
    const add = await discord('PUT', `/channels/${post.id}/thread-members/${userId}`);
    const addAgain = await discord('PUT', `/channels/${post.id}/thread-members/${userId}`);
    return { add: add.status, addAgainWhenAlreadyMember: addAgain.status };
  },
  async mentionInStarter() {
    return {};
  },
  async mentionDefault(post) {
    return sendMention(post, { content: `Spike: plain mention ${mention}` });
  },
  async mentionSilent(post) {
    return sendMention(post, {
      content: `Spike: silent mention ${mention}`,
      flags: SUPPRESS_NOTIFICATIONS,
      allowed_mentions: { users: [userId] },
    });
  },
  async mentionParseNone(post) {
    return sendMention(post, {
      content: `Spike: mention with parse none ${mention}`,
      allowed_mentions: { parse: [] },
    });
  },
  async mentionAddedByEdit(post) {
    const sent = await discordOk('POST', `/channels/${post.id}/messages`, { content: 'Spike: message to be edited' });
    const edit = await discord('PATCH', `/channels/${post.id}/messages/${sent.id}`, {
      content: `Spike: mention added by an edit ${mention}`,
      allowed_mentions: { users: [userId] },
    });
    return { edit: edit.status, editedMentions: edit.body?.mentions?.map((user) => user.id) };
  },
  async mentionByStarterEditThenRevert(post) {
    return editStarterThenRevert(post, SETTLE_MS);
  },
  async mentionByStarterEditImmediateRevert(post) {
    return editStarterThenRevert(post, 0);
  },
  // The post's starter is a Components V2 message (see createPost), the
  // likely shape of a status card: it cannot carry a content field.
  async mentionByComponentsV2StarterEditThenRevert(post) {
    const starter = await starterMessage(post);
    const original = starter.components;
    const withMention = await discord('PATCH', `/channels/${post.id}/messages/${starter.id}`, {
      components: [...original, { type: TEXT_DISPLAY, content: `Following: ${mention}` }],
      allowed_mentions: { users: [userId] },
    });
    await sleep(SETTLE_MS);
    const reverted = await discord('PATCH', `/channels/${post.id}/messages/${starter.id}`, {
      components: original,
      allowed_mentions: { parse: [] },
    });
    return {
      starterFlags: starter.flags,
      editWithMention: withMention.status,
      editBody: withMention.status >= 300 ? withMention.body : undefined,
      editedMentions: withMention.body?.mentions?.map((user) => user.id),
      revert: reverted.status,
    };
  },
  async archivedPost(post) {
    const archive = await discord('PATCH', `/channels/${post.id}`, { archived: true });
    const add = await discord('PUT', `/channels/${post.id}/thread-members/${userId}`);
    const starter = await starterMessage(post);
    const edit = await discord('PATCH', `/channels/${post.id}/messages/${starter.id}`, {
      content: `${starter.content} ${mention}`,
      allowed_mentions: { users: [userId] },
    });
    const afterAttempts = await discordOk('GET', `/channels/${post.id}`);
    return {
      archive: archive.status,
      archivedAfterArchive: archive.body?.thread_metadata?.archived,
      addWhileArchived: { status: add.status, body: add.body },
      editWhileArchived: { status: edit.status, body: edit.status >= 300 ? edit.body : undefined },
      archivedAfterAttempts: afterAttempts.thread_metadata?.archived,
    };
  },
  async archivedPostUnarchiveFirst(post) {
    const archive = await discord('PATCH', `/channels/${post.id}`, { archived: true });
    const unarchive = await discord('PATCH', `/channels/${post.id}`, { archived: false });
    const edits = await EXPERIMENTS.mentionByStarterEditThenRevert(post);
    const rearchive = await discord('PATCH', `/channels/${post.id}`, { archived: true });
    return { archive: archive.status, unarchive: unarchive.status, ...edits, rearchive: rearchive.status };
  },
  async silentMentionThenDelete(post) {
    const steps = await sendMention(post, {
      content: `Spike: silent mention, deleted right away ${mention}`,
      flags: SUPPRESS_NOTIFICATIONS,
      allowed_mentions: { users: [userId] },
    });
    await sleep(SETTLE_MS);
    const remove = await discord('DELETE', `/channels/${post.id}/messages/${steps.messageId}`);
    return { ...steps, deleteMention: remove.status };
  },
  async botLeavesAndRejoins(post) {
    const leave = await discord('DELETE', `/channels/${post.id}/thread-members/@me`);
    const join = await discord('PUT', `/channels/${post.id}/thread-members/@me`);
    return { leave: leave.status, join: join.status };
  },
};

async function editStarterThenRevert(post, pauseMs) {
  const starter = await starterMessage(post);
  const withMention = await discord('PATCH', `/channels/${post.id}/messages/${starter.id}`, {
    content: `${starter.content} ${mention}`,
    allowed_mentions: { users: [userId] },
  });
  await sleep(pauseMs);
  const reverted = await discord('PATCH', `/channels/${post.id}/messages/${starter.id}`, {
    content: starter.content,
    allowed_mentions: { parse: [] },
  });
  return {
    editWithMention: withMention.status,
    editedMentions: withMention.body?.mentions?.map((user) => user.id),
    revert: reverted.status,
  };
}

async function starterMessage(post) {
  const messages = await discordOk('GET', `/channels/${post.id}/messages?limit=5`);
  return messages.at(-1);
}

async function sendMention(post, payload) {
  const sent = await discord('POST', `/channels/${post.id}/messages`, payload);
  return {
    send: sent.status,
    messageId: sent.body?.id,
    sentFlags: sent.body?.flags,
    sentMentions: sent.body?.mentions?.map((user) => user.id),
  };
}

async function findOrCreateForum() {
  const channels = await discordOk('GET', `/guilds/${guildId}/channels`);
  const existing = channels.find((channel) => channel.name === FORUM_NAME && channel.type === GUILD_FORUM);
  if (existing) return existing;
  const created = await discord('POST', `/guilds/${guildId}/channels`, { name: FORUM_NAME, type: GUILD_FORUM });
  if (created.status >= 300) {
    console.log(JSON.stringify({ step: 'createForum', status: created.status, body: created.body }));
    process.exit(1);
  }
  return created.body;
}

async function findTextChannel() {
  const channels = await discordOk('GET', `/guilds/${guildId}/channels`);
  return channels.find((channel) => channel.name === TEXT_CHANNEL_NAME && channel.type === 0);
}

async function createPost(parent, experiment) {
  const name = `spike-follow-${context}-${experiment}`;
  if (context === 'forum') {
    const starterContent = experiment === 'mentionInStarter'
      ? `Spike: starter message mentioning ${mention}`
      : `Spike: ${experiment}`;
    const message = experiment.includes('ComponentsV2')
      ? { flags: IS_COMPONENTS_V2, components: [{ type: TEXT_DISPLAY, content: `Spike: ${experiment}` }] }
      : { content: starterContent };
    return discordOk('POST', `/channels/${parent.id}/threads`, { name, auto_archive_duration: 10080, message });
  }
  const thread = await discordOk('POST', `/channels/${parent.id}/threads`, {
    name,
    type: PUBLIC_THREAD,
    auto_archive_duration: 10080,
  });
  const firstContent = experiment === 'mentionInStarter'
    ? `Spike: first message mentioning ${mention}`
    : `Spike: ${experiment}`;
  await discordOk('POST', `/channels/${thread.id}/messages`, { content: firstContent });
  return thread;
}

function summarizeMessage(message) {
  return {
    id: message.id,
    type: message.type,
    authorId: message.author?.id,
    authorIsBot: message.author?.id === BOT_USER_ID,
    content: message.content,
    mentions: message.mentions?.map((user) => user.id),
    flags: message.flags,
    timestamp: message.timestamp,
  };
}

async function observe(post) {
  await sleep(SETTLE_MS);
  const member = await discord('GET', `/channels/${post.id}/thread-members/${userId}`);
  const messages = await discordOk('GET', `/channels/${post.id}/messages?limit=20`);
  const systemLines = messages.filter((message) => ![0, 19].includes(message.type));
  const channel = await discordOk('GET', `/channels/${post.id}`);
  return {
    postCounters: {
      lastMessageId: channel.last_message_id,
      messageCount: channel.message_count,
      totalMessageSent: channel.total_message_sent,
      memberCount: channel.member_count,
      archived: channel.thread_metadata?.archived,
    },
    targetIsMember: member.status === 200,
    targetMember: member.status === 200 ? member.body : { status: member.status, body: member.body },
    messages: messages.reverse().map(summarizeMessage),
    systemLines: systemLines.map(summarizeMessage),
  };
}

// Tries to delete each system line the bot found, to see whether that is a
// usable mitigation. Records the status and error body, deletes nothing else.
async function tryDeleteSystemLines(post, systemLines) {
  const attempts = [];
  for (const line of systemLines) {
    const remove = await discord('DELETE', `/channels/${post.id}/messages/${line.id}`);
    attempts.push({ messageId: line.id, type: line.type, status: remove.status, body: remove.body });
  }
  return attempts;
}

const parent = context === 'forum' ? await findOrCreateForum() : await findTextChannel();
const names = only.length ? only : Object.keys(EXPERIMENTS);
for (const experiment of names) {
  const post = await createPost(parent, experiment);
  const before = await discord('GET', `/channels/${post.id}/thread-members/${userId}`);
  const steps = await EXPERIMENTS[experiment](post);
  const after = await observe(post);
  const deleteSystemLines = await tryDeleteSystemLines(post, after.systemLines);
  console.log(JSON.stringify({
    observedAt: new Date().toISOString(),
    context,
    experiment,
    parentId: parent.id,
    postId: post.id,
    postName: post.name,
    targetWasMemberBefore: before.status === 200,
    steps,
    ...after,
    deleteSystemLines,
  }));
}
