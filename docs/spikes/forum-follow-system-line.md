# Spike: system line when the bot makes someone follow a post

**Answer.** Yes. When the bot calls Add Thread Member (`PUT /channels/{post}/thread-members/{user}`) on a forum post, Discord posts one system message of type `1` (`RECIPIENT_ADD`) in the post, authored by the bot, with empty content and the added user in `mentions`. It is an ordinary message of the post, so everyone who can read the post sees it, and it becomes the post's last message, which bumps the post in the forum's activity order. The bot cannot delete it, even with Manage Messages (`403`, code `50021`, "Cannot execute action on a system message").

**How to avoid it.** Any resolved mention of the user by the bot makes them follow the post, without any system line. The quietest form, observed here, is to **edit a message the bot already owns (the status card) so it mentions the person, with `allowed_mentions: { users: [<id>] }`, then edit the mention away**. The person becomes a thread member at the first edit and stays one after the revert; no message is added, the post is not bumped, and by all reports an edit never sends a notification. Janus should use that, never Add Thread Member.

Observed on 2026-12-05 between 08:44 and 08:48 UTC, in the test guild "Dev server", with the dev application "Janus dev" (API v10). The guild is not a Community server.

## Observed in the test guild

Each experiment ran in its own fresh post of the forum channel `spike-follow-forum` (`1578693559803056350`), so the target (the guild owner, the only human member) was not a thread member before it, except where noted. The bot created every post, with a neutral starter message. After each action the script waited 2.5 s, then read `GET /channels/{post}/thread-members/{user}` and `GET /channels/{post}/messages`, then tried to delete every message whose type is neither `0` nor `19`.

| Experiment | Post | Target follows? | Messages in the post afterwards | System line |
| --- | --- | --- | --- | --- |
| `PUT .../thread-members/{user}`, then the same call again | `1578693561589829712` | yes (`204`, `204`) | starter, type `1` | one `RECIPIENT_ADD`, not deletable; the second call adds none |
| Mention in the starter message at creation | `1578693614962352188` | yes, from creation | starter | none |
| Later bot message with a plain mention | `1578693630951034991` | yes | starter, the mention message | none |
| Later bot message, mention, `flags: 4096` (`SUPPRESS_NOTIFICATIONS`), `allowed_mentions: { users: [id] }` | `1578693649632591922` | yes | starter, the mention message (flags `4096`) | none |
| Later bot message, mention, `allowed_mentions: { parse: [] }` | `1578693669052092558` | **no** (`404`, code `10007`) | starter, the message (empty `mentions`) | none |
| New bot message edited to add a mention, `allowed_mentions: { users: [id] }` | `1578693687364423800` | yes | starter, the edited message | none |
| Silent mention message, deleted 2.5 s later (`204`) | `1578693709686382622` | yes, kept after the delete | starter only | none |
| Starter message edited to add a mention, reverted 2.5 s later | `1578693957095784478` | yes, kept after the revert | starter only | none |
| Same, reverted right away (about 0.4 s, the script's request spacing) | `1578694434118172824` | yes, kept after the revert | starter only | none |
| Same on a Components V2 starter (`flags: 32768`): a Text Display with the mention appended, then removed | `1578694341122195477` | yes, kept after the revert | starter only | none |
| Bot leaves the post (`DELETE .../@me`) and joins it again (`PUT .../@me`), both `204` | `1578693741265424394` | not concerned | starter only | none |
| Post archived (`PATCH { archived: true }`), then `PUT .../thread-members/{user}` and a starter edit | `1578693991447400498` | yes, through the `PUT` (`204`); the edit fails (`400`, code `50083`, "Thread is archived") | starter, type `1` | one `RECIPIENT_ADD`, posted while the post stays archived; deleting it fails with `50083` |
| Post archived, unarchived (`PATCH { archived: false }`), starter edited with a mention and reverted, archived again | `1578694104542347334` | yes | starter only | none |
| Comparison: `PUT .../thread-members/{user}` in a public thread of `#general` | `1578694143578734634` | yes | first message, type `1` | one `RECIPIENT_ADD`, `403` `50021` on delete, as in the forum |

The system line, as the API returns it in the first post:

```json
{
  "id": "1578693565167706196",
  "type": 1,
  "author": { "id": "1578564390074974320" },
  "content": "",
  "mentions": [{ "id": "<target user>" }],
  "flags": 0,
  "timestamp": "2026-12-05T08:44:36.644000+00:00"
}
```

Its delete attempt, with Manage Messages granted:

```text
DELETE /channels/1578693561589829712/messages/1578693565167706196
403 {"message": "Cannot execute action on a system message", "code": 50021}
```

Effect on the post object (`GET /channels/{post}` right after the experiments):

| Post | `last_message_id` | `message_count` | `total_message_sent` | `member_count` |
| --- | --- | --- | --- | --- |
| Add Thread Member | the system line | 1 | 1 | 2 |
| Mention in the starter | the starter | 0 | 0 | 2 |
| Silent mention then delete | the deleted message | 0 | 1 | 2 |
| Starter edit then revert (all three variants) | the starter | 0 | 0 | 2 |
| Mention with `parse: []` | the message | 1 | 1 | 1 |

Other observations:

- The thread member object is the same whatever made the person follow: `{ "id": <post>, "user_id": <user>, "join_timestamp": ..., "flags": 0 }`. The method changes the visible trace, not the membership.
- Membership is not removed when the mention is edited away or the mentioning message is deleted.
- A mention that does not resolve (not listed in `allowed_mentions`, so absent from the message's `mentions`) does not make the person follow. Membership follows the message's `mentions` array, not the text.
- `PUT .../thread-members/{user}` on an archived post succeeded, posted the line, and left the post archived, although the documentation says the call requires a thread that is not archived. Editing a message in an archived post fails; unarchiving with Manage Threads first works.
- Creating the forum channel (`POST /guilds/{guild}/channels` with `type: 15`) succeeded in this guild, whose `features` list is empty (not a Community server). No Community step was needed.

What the API does not show: how the Discord client renders the type `1` message in a forum post (documentation and common experience say "<bot> added <user> to the thread"), and which of these actions sent a push or desktop notification to the target. The bot cannot observe another user's notifications.

## Read in the documentation, or inferred

- Add Thread Member: "Adds another member to a thread. Requires the ability to send messages in the thread. Also requires the thread is not archived." ([Channel resource](https://docs.discord.com/developers/resources/channel), Add Thread Member). The archived part did not hold in this test.
- "`RECIPIENT_ADD` and `RECIPIENT_REMOVE` have been repurposed to also send when a user is added to or removed from a thread by someone else" ([Threads topic](https://docs.discord.com/developers/topics/threads), New Message Types). This matches the observation, and implies that a member removed by the bot (`DELETE .../thread-members/{user}`) gets a type `2` line. Not tested.
- The Message Types table marks `RECIPIENT_ADD` and `RECIPIENT_REMOVE` as not deletable ([Message resource](https://docs.discord.com/developers/resources/message), Message Types). Observed.
- `SUPPRESS_NOTIFICATIONS` (`1 << 12`): "this message will not trigger push and desktop notifications" (Message resource, Message Flags). It does not say the mention badge is suppressed; in the client, a silent message still counts as a mention (inferred from common experience, not verified).
- The Allowed Mentions object decides which mentions in the content resolve; `parse: []` resolves none, and `parse` cannot be combined with `users` (Message resource, Allowed Mentions). On an edit, `mentions` is rebuilt from the new content under the edit's `allowed_mentions`.
- Edits do not send notifications for mentions they add. This is not in the official documentation; it is reported consistently by users and library maintainers ([Discord feedback forum](https://support.discord.com/hc/de/community/posts/360050108511-Editting-message-with-a-new-tag-doesn-t-send-notification-to-that-user), [discord.js discussion](https://www.github.com/discordjs/discord.js/discussions/9483)).
- Following a forum post in the client is joining its thread (forum posts are public threads: "threads in forum channels behave in the same way as in text channels", Threads topic, Forums). Once a person follows, their notifications for the post's messages depend on their own thread notification setting. User reports say a joined thread defaults to "All messages" and does not inherit the server setting ([feedback forum thread](https://support.discord.com/hc/en-us/community/posts/4405097625879-Setting-for-Default-Notifications)). The bot cannot read or change another member's setting: the `flags` it reads back are `0` for everyone.
- Seeing other users join or leave a thread through the gateway (Thread Members Update) "require[s] the `GUILD_MEMBERS` Gateway Intent" (Threads topic, Syncing for other users). This matters for the design's "Someone leaves the event post" policy; it was not tested here.

## Options for Janus

| Way to make the person follow | Visible trace in the post | Notification to the person (from the action itself) | Notes |
| --- | --- | --- | --- |
| Add Thread Member | One undeletable system line per person; bumps the post | Unknown: the line lists them in `mentions` | Spams the post; the only option that also works on an archived post without unarchiving it |
| Mention in a new message, kept | One message per person | Push, unless `SUPPRESS_NOTIFICATIONS`; mention badge either way (inferred) | Spams the post |
| Silent mention in a new message, then delete it | Nothing kept; the message flashes for viewers of the post | No push; a mention badge may stay after the delete (inferred) | The post's `last_message_id` still points at the deleted message, so the post may still look bumped or unread to others (inferred). Two requests per person |
| Edit the status card to mention the person, then edit it back | Nothing kept; the mention can flash on the card | None, by all reports | Two card edits per click; fails on an archived post until the bot unarchives it |
| Edit the status card to carry a lasting roster of mentions | The roster becomes part of the card | None, by all reports | A design change (the card shows counts, not names); every later card edit must narrow `allowed_mentions`, or it re-adds people who left |

## Consequence for the design

1. **Recommended.** On Interested or Going, the bot edits the status card (it edits it anyway to update the counts) with the clicker's mention added and `allowed_mentions: { users: [<clicker id>] }`, then edits it back without the mention and with `allowed_mentions: { parse: [] }`. If the card edits are debounced (see the status card rate limit spike), the mention can ride on the counts edit, and the revert on the next edit, so the cost is one extra edit at most. Every other status card edit sends `allowed_mentions: { parse: [] }`, so it never pulls anyone back in.
2. **Never call Add Thread Member** for followers: one line per person in every event post, impossible to clean up.
3. **Archived posts.** Before the edit, Janus unarchives the post if needed (Manage Threads), as it must for any status card edit there. Whether a button on an archived post can still be clicked was not tested.
4. **Mentions make people follow too.** The pending-action mentions in the post (see Notifications) make every mentioned person follow the post, silently. That includes a participant who left the post and chose to stay in the event: the next mention for them brings the post back into their list. This is probably acceptable, but the design should treat it as known behaviour.
5. **Notifications for the followed person.** Following is the point: once they follow, the person receives the post's messages according to their own thread setting, which the bot cannot set (reportedly "All messages" by default). That is the same for every method above; the methods differ only in the notification the act of following causes, and the edit is the only one that causes none.

## Limits of this test

- One target user, the guild owner. An owner can see everything; a member with fewer rights may differ, though nothing here depends on rights other than reading the post.
- Notifications were not observed: the bot cannot see them. The owner should have been pinged by the two plain mentions (the starter mention and the later plain mention); whether the system lines, the silent mentions or the edits notified them too can be checked against the posts listed above.
- The client rendering of the system line was not observed, only the API object.
- Locked posts, removal of a member (type `2` line), private threads, and mentions inside embeds were not tested.

## Prototype

In [`forum-follow-system-line/`](forum-follow-system-line/): Node 22 scripts, no dependencies. Set `DISCORD_BOT_TOKEN` and `DISCORD_TEST_GUILD_ID` (and `NODE_EXTRA_CA_CERTS` behind a TLS-intercepting proxy), then from that folder:

```sh
node check-permissions.mjs                      # exits 0 once the bot has Manage Channels
node run-experiments.mjs forum <user-id>        # every experiment, one new post each
node run-experiments.mjs thread <user-id> addThreadMember   # comparison in #general
```

`run-experiments.mjs` takes experiment names after the user id to run only those. It prints one JSON record per experiment. The records of this observation are in [`observed-2026-12-05.jsonl`](forum-follow-system-line/observed-2026-12-05.jsonl), with the target's id replaced by `TARGET_USER_ID`. The first eight forum records were taken before the script recorded the post counters, which were read separately and are in the table above.
