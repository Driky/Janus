# 0042. The bot asks for the forum permissions it gives itself, plus Manage Channels and Manage Roles

Date: 2026-12-05 · Status: Accepted

## Context

The bot locks the forum so only it creates posts and sets tags: an `@everyone` overwrite denies Send Messages, every tag is moderated and the forum requires a tag ([finding](../spikes/forum-bot-only-posts.md)). The `@everyone` deny also takes Send Messages from the bot, so the bot needs an overwrite of its own on the forum. Discord lets a bot give, in an overwrite, only what it holds in the Discord server. An `@everyone` or role overwrite on the forum can deny the bot a permission.

## Decision

The invite link asks for `292326296592`: the permissions the bot gives itself in its own overwrite on the forum (View Channel, Send Messages, Embed Links, Manage Threads, Send Messages in Threads and Read Message History), plus Manage Channels and Manage Roles to lock the forum.

The bot's grant is a member overwrite on its user ID holding every permission it needs there, since a member overwrite is applied after every role overwrite (#40, [finding](../spikes/forum-bot-only-posts.md)). Rejected: an overwrite on its managed role, which a role deny could still beat, and allowing only Send Messages, since a later change to the bot's role in the Discord server would then break the forum (#40).

Read Message History lets the bot list the forum's closed posts and a post's messages. Without it Discord answers a listing of messages with none rather than a refusal, so the withdrawal notice would be posted again on every replay, with no sign in the log. It joined the invite link on 2026-12-05, for listing closed posts (#53), and the bot's own overwrite on 2026-12-11 (#81), so that an `@everyone` or role overwrite on the forum denying it cannot take it away.

## Consequences

- A forum set up before a permission was added keeps its old overwrite until `/setup` runs again there, which is an upgrade step; the deploy of the withdrawal notice required it on every existing forum (#81, #139).
- A role without one of the six makes `/setup` fail, and the reply says to grant it.
- The spike's minimal set left Read Message History out, as nothing needed it then, and warned that a later feature reading messages back would (#40, [finding](../spikes/forum-bot-only-posts.md)). It stayed out of the overwrite at first because the dev bot's role lacked it and could not grant it to itself, so adding it would have broken `/setup` in the test Discord server (#53).
- Administrator is never asked for; Pin Messages, Manage Messages, Add Reactions and Create Public Threads are not needed ([finding](../spikes/forum-bot-only-posts.md)).
