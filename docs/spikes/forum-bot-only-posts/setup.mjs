// Creates the spike's Discord objects, or reuses them when they exist:
// the role spike-lock-member (given to the bot, so the bot can stand in for
// a member) and the forum spike-lock-forum with the recommended settings.
//
//   node setup.mjs
//
// Needs MANAGE_CHANNELS and MANAGE_ROLES at server level. Forum channels
// need a Community server: if Discord refuses, the exact error is printed.
import { api, GUILD_ID, must, names } from "./discord.mjs";
import {
  botUser,
  findForum,
  findMemberRole,
  forumCreatePayload,
  MEMBER_ROLE_NAME,
  MEMBER_ROLE_PERMISSIONS,
  REQUIRE_TAG,
  START_HERE_TAG,
} from "./forum.mjs";

const bot = await botUser();
const guildPerms = await must("GET", `/guilds/${GUILD_ID}/permissions/member/${bot.id}`);
console.log(`bot ${bot.id} server permissions ${guildPerms.permissions}: ${names(guildPerms.permissions).join(", ")}`);

let role = await findMemberRole();
if (!role) {
  role = await must("POST", `/guilds/${GUILD_ID}/roles`, {
    name: MEMBER_ROLE_NAME,
    permissions: MEMBER_ROLE_PERMISSIONS.toString(),
    mentionable: false,
  });
  console.log(`created role ${role.id} at position ${role.position}`);
}
const member = await must("GET", `/guilds/${GUILD_ID}/members/${bot.id}`);
if (!member.roles.includes(role.id)) {
  await must("PUT", `/guilds/${GUILD_ID}/members/${bot.id}/roles/${role.id}`);
  console.log(`gave ${MEMBER_ROLE_NAME} to the bot`);
}

let forum = await findForum();
if (!forum) {
  const created = await api("POST", `/guilds/${GUILD_ID}/channels`, forumCreatePayload(bot.id));
  if (created.status !== 201) {
    console.error(`forum creation refused: ${created.status} ${JSON.stringify(created.body)}`);
    process.exit(1);
  }
  forum = created.body;
  console.log(`created forum ${forum.id}`);
}
// Observed on 2026-12-05: Create Guild Channel accepts `flags` but returns
// the forum with flags 0, so REQUIRE_TAG is set with a second request.
if ((forum.flags & REQUIRE_TAG) === 0) {
  forum = await must("PATCH", `/channels/${forum.id}`, { flags: forum.flags | REQUIRE_TAG });
  console.log(`set REQUIRE_TAG, flags now ${forum.flags}`);
}
// The Start here tag was added after the first run; add it to an older forum.
if (!forum.available_tags.some((t) => t.name === START_HERE_TAG)) {
  const available = [...forum.available_tags, { name: START_HERE_TAG, moderated: true }];
  forum = await must("PATCH", `/channels/${forum.id}`, { available_tags: available });
  console.log(`added the ${START_HERE_TAG} tag`);
}
console.log(JSON.stringify({ forum: forum.id, role: role.id, flags: forum.flags, tags: forum.available_tags, overwrites: forum.permission_overwrites }, null, 2));
