# Spike: lock the forum to bot-created posts

**Answer.** Yes, the forum can be locked so that only the bot creates posts and sets tags while members still reply, react, follow posts and add people to them. Three settings on the forum channel do it:

1. a channel overwrite on `@everyone` that **denies `SEND_MESSAGES`** (`2048`), which in a forum is the permission to create posts, while replies inside posts need `SEND_MESSAGES_IN_THREADS`, which stays inherited;
2. **every tag moderated** (`moderated: true`), so adding or removing any tag needs `MANAGE_THREADS`;
3. the **`REQUIRE_TAG`** channel flag (`16`), which, combined with all tags being moderated, blocks post creation a second time even if someone later re-allows `SEND_MESSAGES`.

The bot must then get its own member overwrite on the forum, because the `@everyone` deny also removes the bot's `SEND_MESSAGES`. The minimal set the bot needs on the forum, observed by removing one permission at a time, is `VIEW_CHANNEL`, `SEND_MESSAGES`, `SEND_MESSAGES_IN_THREADS`, `MANAGE_THREADS` and `EMBED_LINKS` (allow `292057795584`). To create and configure the forum, the bot also needs `MANAGE_CHANNELS` and `MANAGE_ROLES` at server level, which makes the forum part of the install permissions `292326231056`.

Observed on 2026-12-05 between 08:46 and 08:53 UTC in the test guild "Dev server" (`1578565552949952554`), Discord API v10, with the dev application "Janus dev" (`1578564390074974320`) holding the managed role "Janus dev" (permissions `2252128647212144`, no Administrator). The guild is **not** a Community server (`features: []`), yet the bot created the forum channel.

## Recommended forum configuration

| Setting | Value | Why |
| --- | --- | --- |
| Channel type | `15` (`GUILD_FORUM`) | |
| Overwrite on `@everyone` (id = guild id, type `0`) | allow `0`, deny `2048` (`SEND_MESSAGES`) | Members cannot create posts. Everything else (view, reply, react, history, commands) stays inherited from the server, so a server that hides channels from unverified members keeps doing so. |
| Overwrite on the bot (bot user id, type `1`) | allow `292057795584` = `VIEW_CHANNEL` (`1024`) + `SEND_MESSAGES` (`2048`) + `EMBED_LINKS` (`16384`) + `MANAGE_THREADS` (`17179869184`) + `SEND_MESSAGES_IN_THREADS` (`274877906944`); deny `0` | Puts back the `SEND_MESSAGES` the `@everyone` deny removes, and pins down the rest so a later server-level change to the bot's role cannot break the forum. A member overwrite is applied last, so no role deny can override it. |
| `flags` | `16` (`REQUIRE_TAG`) | Second lock on post creation (see Evidence, phase 2). Set it with a `PATCH` after creating the channel: Discord ignored it in the create request. |
| `available_tags` | `Gauging interest`, `Picking a date`, `Scheduled`, `Settling up`, `Done`, `Cancelled`, `Start here`, each with `moderated: true` | Only holders of `MANAGE_THREADS` (the bot, Discord server moderators, Discord server admins) can add or remove a tag. `REQUIRE_TAG` applies to the bot too, so the pinned "Start here" post needs a tag of its own. |
| `default_reaction_emoji` | leave unset (`null`) | Not needed for the lock. If set, it only changes which emoji the client offers on each post; members could react with it in the test either way. |
| Parent category | none, or a category whose permissions are not synced to the forum | Syncing a category's permissions replaces the forum's overwrites and removes the lock. |

## Minimal bot permissions

| Scope | Permissions | Bitfield | Needed for |
| --- | --- | --- | --- |
| Forum overwrite (bot member) | `VIEW_CHANNEL`, `SEND_MESSAGES`, `SEND_MESSAGES_IN_THREADS`, `MANAGE_THREADS`, `EMBED_LINKS` | `292057795584` | Everything Janus does in the forum (table below) |
| Server level, forum part of the install link | the five above plus `MANAGE_CHANNELS` (`16`) and `MANAGE_ROLES` (`268435456`) | `292326231056` | Creating the forum, setting its tags and flag, writing the two overwrites. Discord only lets a bot allow, in an overwrite, permissions it already has in the server, so the five forum permissions are needed at server level too. |
| Not needed | `READ_MESSAGE_HISTORY`, `PIN_MESSAGES`, `MANAGE_MESSAGES`, `ADD_REACTIONS`, `CREATE_PUBLIC_THREADS`, `ADMINISTRATOR` | | Nothing Janus does in the forum failed without them. Pinning a single message (not the post) would need `PIN_MESSAGES` (`2251799813685248`) and `READ_MESSAGE_HISTORY` (`65536`) together; the design pins a post, not a message. |

Which permission each bot action needs, observed with the minimal set and with one permission removed at a time (phase 3 and 4 below):

| Bot action | API call | Needs |
| --- | --- | --- |
| Create a post with a tag | `POST /channels/{forum}/threads` with `applied_tags` | `SEND_MESSAGES`, `MANAGE_THREADS` (the tags are moderated) |
| Change a post's tags | `PATCH /channels/{post}` `applied_tags` | `MANAGE_THREADS`, `SEND_MESSAGES_IN_THREADS` |
| Edit its starter message (status card) | `PATCH /channels/{post}/messages/{post}` | only being the author; it worked without any of the removed permissions |
| Post a reply (milestone, digest, mention) | `POST /channels/{post}/messages` | `SEND_MESSAGES_IN_THREADS` |
| Embeds in a new post or reply | same calls | `EMBED_LINKS`: without it the call still succeeds but the embeds are silently dropped (`embeds: 0` in the response). An edit kept its embed without it. |
| Pin the "Start here" post | `PATCH /channels/{post}` `flags: 2` | `MANAGE_THREADS`, `SEND_MESSAGES_IN_THREADS` |
| Add someone to a post (make them follow it) | `PUT /channels/{post}/thread-members/{user}` | `SEND_MESSAGES_IN_THREADS` |
| Remove someone from a post | `DELETE /channels/{post}/thread-members/{user}` | `MANAGE_THREADS` (the member proxy was refused; not part of the one-at-a-time removal) |
| Set Done, lock and archive in one call | `PATCH /channels/{post}` `{applied_tags, locked: true, archived: true}` | `MANAGE_THREADS`, `SEND_MESSAGES_IN_THREADS` |
| Reply in a locked post | `POST /channels/{post}/messages` | `MANAGE_THREADS` (the member proxy was refused; not part of the one-at-a-time removal) |

`VIEW_CHANNEL` was not removed in the test (see Limits); Discord's documentation makes it a requirement for any thread in the channel.

## Evidence

### Setup (observed)

- `GET /guilds/{guild}` returned `features: []`: not a Community server.
- `POST /guilds/{guild}/channels` with the body below returned **201** and created forum `1578694137836732426` with the tags, the default reaction and both overwrites, but with `flags: 0`. A following `PATCH /channels/{forum}` `{"flags": 16}` returned 200 with `flags: 16`.

  ```json
  {"name": "spike-lock-forum", "type": 15, "topic": "Spike: only the bot creates posts and sets tags; members reply.",
   "flags": 16,
   "available_tags": [{"name": "Gauging interest", "moderated": true}, "...", {"name": "Open (test only)", "moderated": false}],
   "default_reaction_emoji": {"emoji_id": null, "emoji_name": "👍"},
   "permission_overwrites": [{"id": "1578565552949952554", "type": 0, "allow": "0", "deny": "2048"},
                             {"id": "1578564390074974320", "type": 1, "allow": "292057861120", "deny": "0"}]}
  ```

  The first run's bot overwrite still held `READ_MESSAGE_HISTORY` (`292057861120`); the necessity test removed it and the final overwrite is `292057795584`. The "Start here" tag was added later with a `PATCH` of `available_tags` (200).
- Role `spike-lock-member` (`1578694131935346879`) was created with server-level permissions `309237763136` (`VIEW_CHANNEL`, `SEND_MESSAGES`, `SEND_MESSAGES_IN_THREADS`, `CREATE_PUBLIC_THREADS`, `ADD_REACTIONS`, `READ_MESSAGE_HISTORY`, `EMBED_LINKS`, `ATTACH_FILES`), like a typical "member" role, and given to the bot for the experiment.

### How the bot stood in for a member (observed)

A member overwrite is applied after every role overwrite, and only Administrator escapes overwrites. For the member phases the bot put on its own forum overwrite a deny of every permission it holds beyond what `GET /channels/{forum}/permissions/role/{spike-lock-member}?implicit=false` returns (that endpoint computes `@everyone` plus that role with the forum's overwrites, and nothing else). `MANAGE_ROLES` was never denied, so the bot could always rewrite its own overwrite. After each change, `GET /channels/{forum}/permissions/member/{bot}?implicit=false` confirmed the result:

| Who | Computed permissions on the forum | Note |
| --- | --- | --- |
| Regular member (`@everyone` + `spike-lock-member`) | `2248473465833025` | The server's `@everyone` permissions minus `SEND_MESSAGES`: the role's server-level `SEND_MESSAGES` did not beat the channel's `@everyone` deny |
| Bot as member proxy | `2248473734268481` | Exactly the member's set plus `MANAGE_ROLES` (`268435456`), nothing else |
| Bot with the minimal set | `292326231040` | The five permissions plus `MANAGE_ROLES` |
| Bot with the production overwrite | `4500290727833201` | All of its role's permissions |
| Owner | `18014398509481983` | Every bit: the owner bypasses all overwrites |

### Results (observed, run 2 at 08:50:55 to 08:51:51 UTC, phase 3 again at 08:53:07)

Errors are Discord's `code` and `message`. Every refusal was a 403 except where a 400 is shown.

| Phase | Action | Status |
| --- | --- | --- |
| 0. Bot without its overwrite (role grants only) | Create a post with a tag | 403 `50001 Missing Access` |
| 1. Member proxy, production overwrites | Create a post: no tag, moderated tag, unmoderated tag | 403 `50001 Missing Access` (all three) |
| | Reply in a post | 200 |
| | React with a new emoji, react with the default emoji | 204, 204 |
| | Leave (unfollow) then join (follow) the post | 204, 204 |
| | Add someone to the post | 204 |
| | Remove someone from the post | 403 `50001 Missing Access` |
| | Read the post's messages | 200, 3 messages |
| | As the post's creator: swap moderated tags, add the unmoderated tag, rename, archive | 403 `50013 Missing Permissions` (all four) |
| | As the starter message's author: edit it | 200 |
| | Pin the post, pin a message, lock the post | 403 `50013 Missing Permissions` |
| | Reply in a locked post | 403 `50001 Missing Access` |
| 2. Member proxy, `@everyone` deny removed | Create a post with no tag | 400 `40067 A tag is required to create a forum post in this channel` |
| | Create a post with a moderated tag | 403 `50001 Missing Access` |
| | Create a post with the unmoderated tag | 201 |
| | As that post's creator: add a moderated tag | 403 `50001 Missing Access` |
| | As creator: remove every tag | 400 `40067` |
| | As creator: rename, archive | 200, 200 |
| 3. Bot with the minimal set | Create a post with no tag | 400 `40067` |
| | Create a post with a moderated tag, embed and button | 201, embed kept |
| | Change moderated tags | 200 |
| | Edit its starter message | 200 |
| | Reply with a (suppressed) mention and an embed | 200 |
| | Remove every tag | 400 `40067` |
| | Add someone to the post, then remove them | 204, 204 |
| | Read messages without `READ_MESSAGE_HISTORY` | 200, but an empty list |
| | Create the "Start here" post with the Start here tag, pin it | 201, 200 |
| | Pin a second post while one is pinned | 400 `30047 Maximum number pinned threads in this channel reached (1).` |
| | Pin a message: without `PIN_MESSAGES`; with it only; with it and `READ_MESSAGE_HISTORY` | 403 `50001`, 403 `50001`, 204 |
| | Reply in a locked post | 200 |
| | Set Done, lock and archive in one `PATCH` | 200 |
| 4. Minimal set without `SEND_MESSAGES` | Create a post | 403 `50001` |
| | Change tags, edit starter, reply, add someone, pin the post, close | all succeeded |
| 4. Without `SEND_MESSAGES_IN_THREADS` | Create a post | 201 |
| | Edit starter | 200 |
| | Change tags, reply, add someone, pin the post, close | 403 `50001` (all five) |
| 4. Without `MANAGE_THREADS` | Create a post with a moderated tag, change tags, pin the post, close | 403 `50001` (all four) |
| | Edit starter, reply, add someone | 200, 200, 204 |
| 4. Without `EMBED_LINKS` | Create a post, reply | 201 and 200, but `embeds: 0` |
| | Edit starter | 200, `embeds: 1` |
| | Change tags, add someone, pin the post, close | all succeeded |

The first run (08:48:43 UTC) gave the same results for every step the two runs share. Its phase 4 also showed that removing `READ_MESSAGE_HISTORY` broke none of the bot's actions, which is why it left the set; its pin checks failed with `30047` because the "Start here" post was still pinned, so the second run unpins it first. The scripts never ran into a 429 beyond two short per-route waits of 0.3 and 0.6 seconds.

### What this shows

- **Posting is gated by `SEND_MESSAGES` alone.** The member proxy could not create a post with any tag; with the deny removed it could. Moderators are covered too: the bot holding `MANAGE_THREADS` without `SEND_MESSAGES` (phase 4) could not create a post either.
- **A post creator's own rights also hang on `SEND_MESSAGES`.** With the deny in place, the proxy, though it created the post, could not rename, archive or tag it; with the deny removed (the only difference: `2048` in the computed set), it could rename and archive. So even posts that existed before the lock are frozen for their creators.
- **Moderated tags hold even for a creator who may post.** Adding a moderated tag was refused in phase 2, and with `REQUIRE_TAG` and no unmoderated tag left, a non-moderator cannot create any post at all.
- **`MANAGE_ROLES` ("Manage Permissions" on a channel) grants neither posting nor tagging.** The proxy held it throughout phase 1 and was refused both. It is an escalation path, though: a member holding it on the forum could rewrite the overwrites, so it must never be given to members there.
- **Members keep every normal action:** reply, react (including with the default emoji), follow and unfollow, add someone to a post, read.
- **Only one post can be pinned in a forum,** and the API refuses a second pin with `30047` instead of replacing the first.

## What was read in documentation

- [Permissions](https://docs.discord.com/developers/topics/permissions): `SEND_MESSAGES` "allows for sending messages in a channel and creating threads in a forum (does not allow sending messages in threads)"; the overwrite order (`@everyone` deny then allow, role denies then allows, member deny then allow); `MANAGE_ROLES` is shown as "Manage Permissions" on a channel; `PIN_MESSAGES` is bit 51.
- [Threads › Forums](https://docs.discord.com/developers/topics/threads): creating a post needs only `SEND_MESSAGES` (`CREATE_PUBLIC_THREADS` is ignored); `SEND_MESSAGES` has no effect inside threads; in locked threads, users without `MANAGE_THREADS` cannot send, edit, or change title or tags.
- [Channel resource](https://docs.discord.com/developers/resources/channel): forum tag `moderated` "can only be added to or removed from threads by a member with the `MANAGE_THREADS` permission"; `REQUIRE_TAG` is `1 << 4`; `PINNED` is `1 << 1`; Add Thread Member "requires the ability to send messages in the thread"; Remove Thread Member requires `MANAGE_THREADS`; Edit Channel Permissions requires `MANAGE_ROLES` and only lets a bot allow or deny permissions it has in the server; the Get Channel Member and Role Permissions endpoints used above.
- [Guild resource › Create Guild Channel](https://docs.discord.com/developers/resources/guild): requires `MANAGE_CHANNELS`; overwrites set at creation can only allow or deny permissions the bot has in the server; setting `MANAGE_ROLES` in a channel overwrite is only possible for administrators.
- [Message resource](https://docs.discord.com/developers/resources/message): only the author can edit a message's content; Pin Message requires `PIN_MESSAGES`.
- [Change log](https://docs.discord.com/developers/change-log): `PIN_MESSAGES` split from `MANAGE_MESSAGES` (required alone since February 23, 2026); member and role permission endpoints added October 30, 2026; locked threads restrict non-moderators since March 6, 2023.
- [Forum Channels FAQ](https://support.discord.com/hc/en-us/articles/6208479917079-Forum-Channels-FAQ) (updated 2026-12-02): "In order to create and have forum channels on your server, you must enable Community". The API did not enforce this here (see Limits).

## Limits of the test

- **The member proxy is the bot.** The bot created and authored every post it tested, so the creator and author paths were observed, not those of a member who created nothing. A non-creator can only have fewer rights than a creator (documentation: thread edits need `MANAGE_THREADS` or being the creator), and the creator was already refused everything, so the conclusion holds, but it is inferred. No one but the author can ever edit a message's content, so "a member edits the bot's status card" cannot happen and was not tested.
- **No client.** The API is what enforces permissions, but the client's own behaviour was not seen: whether the "New Post" button is hidden for members, whether the tag picker hides moderated tags, how the default reaction and the Follow button look, how a locked post looks.
- **Bots differ from people** in a few ways that do not touch this question: slowmode never applies to bots, and a bot follows a post through the API (`thread-members/@me`), not a button.
- **Server-level permissions could not be reduced.** The bot's managed role was off limits, so `MANAGE_CHANNELS` and `MANAGE_ROLES` being needed to create the forum is read, not observed. In particular, whether a bot can set overwrites in the create request without `MANAGE_ROLES` was not tested.
- **`VIEW_CHANNEL` was not removed** from the bot: denying it on its own overwrite would most likely also cut it off from editing that overwrite, leaving the forum stuck until a human fixed it.
- **Community.** The forum was created in a non-Community guild, against what the FAQ says. Discord could start enforcing this; and whether the client fully shows a forum in a non-Community server was not checked.
- **Gateway events were not observed** (for example the system line when someone is added to a post; another spike covers that).
- **One guild, one day, one account.** Server owners and administrators bypass every overwrite and can always post and tag; that is Discord's design.

## Checks a human can do in the Discord client

1. Open `#spike-lock-forum` in "Dev server" and confirm the client shows it as a forum, with its posts, the pinned "spike-lock-start-here" post and the tags, although the server is not a Community server.
2. Server Settings › Roles › `spike-lock-member` › "View Server As Role" (if the client offers it), then in the forum: no "New Post" button; the reply box works in an open post; "Edit Tags" is missing or offers no tag; the default 👍 reaction and the Follow button work; locked posts (for example "spike-lock-post locked") refuse replies.
3. As the owner (who bypasses everything), check that the post cards show the moderated tags and the "Done" posts show as closed and locked.

## Consequences for the design

- The Forum layout row "locked so only the bot creates posts and sets tags; members can reply" is confirmed, with the exact settings above. `docs/design.md` now names them and adds the "Start here" tag.
- The forum setup command must, in order: create the forum with both overwrites and the moderated tags, then `PATCH` the `REQUIRE_TAG` flag, then create and pin the "Start here" post with its tag. Pinning fails while another post is pinned, so it must unpin first.
- **Corrected on 2026-12-05, after the spike:** the order above does not work on a forum whose tags are all moderated. Running the `/setup` lock against a fresh forum in the test guild, the overwrites and the tags succeeded, then `PATCH /channels/{forum}` `{"flags": 16}` was refused with 400, code `40066` "There are no tags available that can be set by non-moderators": Discord refuses to turn on `REQUIRE_TAG` while every tag is moderated, even in one `PATCH` with the tags. The spike's own forum got the flag only because it still held the unmoderated "Open (test only)" tag. Probed live the same day: with one unmoderated tag present, `PATCH flags |= 16` answered 200; then a `PATCH` making every tag moderated, with the flag already set, answered 200 and the flag stayed `16`. So the lock sets the tags with `Start here` unmoderated, then the flag, then every tag moderated; on a forum that already requires a tag, one `PATCH` moderates every tag. The bot writes its own overwrite before the `@everyone` deny, and the deny before the tags, so while `Start here` is open the deny keeps most members from posting; a member whose role overwrite allows `SEND_MESSAGES` beats the deny and can post tagged `Start here` until every tag is moderated, and that window stays open if the final tags `PATCH` is refused, until the setup runs again. The evidence above is left as it was observed.
- The bot should check its forum on start or on demand: `GET /channels/{forum}/permissions/role/{guild}` should lack `SEND_MESSAGES` (`2048`), and `GET /channels/{forum}/permissions/member/{bot}` should hold the five permissions. A Discord server admin syncing the forum to a category or editing its overwrites would otherwise silently open it.
- Closing a post (Done tag, lock, archive) is one `PATCH`. Once locked, only `MANAGE_THREADS` holders can reply or reopen, which fits "Done: post closed and locked".
- `READ_MESSAGE_HISTORY` is not needed for the forum work, but without it `GET .../messages` returns an empty list rather than an error. If a later feature reads messages back, add it then.
- Community: forum creation worked without it on 2026-12-05. The setup command should still report Discord's error clearly if a server is refused.

## Rerunning the prototype

The scripts in [`forum-bot-only-posts/`](forum-bot-only-posts/) need Node 22 and no packages:

```sh
export DISCORD_BOT_TOKEN=... DISCORD_TEST_GUILD_ID=...
export SPIKE_LOG=/tmp/spike-lock-log.jsonl SPIKE_RESULTS=/tmp/spike-lock-results.json   # optional
node setup.mjs          # role spike-lock-member, forum spike-lock-forum (reused if present)
node experiment.mjs     # all phases; or e.g. "node experiment.mjs 3 4"
```

The bot needs `MANAGE_CHANNELS` and `MANAGE_ROLES` in the server, and must not be an administrator, otherwise overwrites do not apply to it. `experiment.mjs` creates about a dozen posts per full run, adds the guild owner to some of them (without pinging), and puts the forum back to the recommended overwrites at the end.

## Discord objects created

All in "Dev server", left in place as evidence; they can be deleted.

- Forum `spike-lock-forum` (`1578694137836732426`), with 27 posts named `spike-lock-post ...` and `spike-lock-start-here`.
- Role `spike-lock-member` (`1578694131935346879`), given to the bot during the experiment and taken back at the end.
