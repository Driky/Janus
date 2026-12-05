// Prints the bot's guild-level permissions and the guild features, and exits
// 0 when the bot has Manage Channels (needed to create the spike's forum).
// Usage: node check-permissions.mjs
import { BOT_USER_ID, discordOk, guildId } from './discord.mjs';

const MANAGE_CHANNELS = 1n << 4n;
const PERMISSION_NAMES = {
  0: 'Create Invite', 4: 'Manage Channels', 5: 'Manage Server', 6: 'Add Reactions',
  10: 'View Channel', 11: 'Send Messages', 13: 'Manage Messages', 14: 'Embed Links',
  16: 'Read Message History', 17: 'Mention Everyone', 28: 'Manage Roles',
  31: 'Use Application Commands', 34: 'Manage Threads', 35: 'Create Public Threads',
  38: 'Send Messages in Threads', 51: 'Pin Messages',
};

const member = await discordOk('GET', `/guilds/${guildId}/members/${BOT_USER_ID}`);
const roles = await discordOk('GET', `/guilds/${guildId}/roles`);
const guild = await discordOk('GET', `/guilds/${guildId}`);

const held = new Set([guildId, ...member.roles]);
const permissions = roles
  .filter((role) => held.has(role.id))
  .reduce((bits, role) => bits | BigInt(role.permissions), 0n);
const named = Object.entries(PERMISSION_NAMES)
  .filter(([bit]) => permissions & (1n << BigInt(bit)))
  .map(([, name]) => name);

console.log(JSON.stringify({
  checkedAt: new Date().toISOString(),
  botRoles: roles.filter((role) => member.roles.includes(role.id)).map((role) => role.name),
  permissions: permissions.toString(),
  named,
  guildFeatures: guild.features,
}));
process.exit(permissions & MANAGE_CHANNELS ? 0 : 1);
