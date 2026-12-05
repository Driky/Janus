# Spike: Server Members permission review threshold

**Answer.** There is no server count any more. Since June 10, 2026 Discord
reviews an app's use of the Server Members privileged intent (`GUILD_MEMBERS`)
once the app reaches **10,000 unique users** who can see it across all the
servers it is installed in. Below that, the intent is a self-serve toggle in
the Developer Portal. The old rule, still quoted in parts of Discord's
documentation, was 100 servers. Separately, App Verification (identity check
of the owner) is still required to grow past **100 servers**, but it no longer
includes the intent review.

**Consequence for Janus.** Janus detects people leaving a post in real time,
with the Server Members intent and `THREAD_MEMBERS_UPDATE` gateway events: the
project owner chose this after the spike, accepting the review past 10,000
users and the yearly reapplication. The spike showed the intent is not
strictly required: without it, the REST call Get Thread Member still answers
"is this person still following this post?" for one person at a time (observed
below). That check is the known fallback if Discord ever denies or removes the
intent.

Observed on 2026-12-05 against the dev application "Janus dev" and the test
guild; documentation read on 2026-12-05.

## The threshold, as read

| Question | What the sources say |
| --- | --- |
| Review trigger | "When an app has more than 10,000 unique users who can see your app across all the servers it's in, it requires review for continued access to Privileged Intents" ([Gateway, Privileged Intent Access Review][gw-review]). |
| How users are counted | "We count the number of unique users who have access to your app across all the servers it's installed in" ([announcement][announce]). Another article says "guild-installed users" ([How do I get Privileged Intents][howto]); user installs are not affected ([announcement][announce], Common Questions). |
| Under the threshold | Toggle the intent on the Bot page of the Developer Portal; no application. Only enable what the app needs ([review guide][guide], Step 1). |
| Reaching the threshold | The app or team owner gets an email and/or a system DM, and the portal shows an alert. The app has **90 days** from the notification to apply; if it does not, its privileged intent access is removed, and it can still apply later ([announcement][announce]; [review guide][guide]). |
| During review | The app keeps its current intents, keeps joining servers and reaching new users ([announcement][announce], point 3). |
| After approval | **Annual reapplication**, again with a 90-day window after a notification ([announcement][announce], point 2). |
| What "review" means | A questionnaire in the portal: which intents, the use case for each, data security and privacy questions; screenshots or videos are "especially valuable" ([How do I get Privileged Intents][howto]). Requests are denied when the use case "can be accomplished through interactions or other means without privileged intents" ([review guide][guide], "My intent application was denied"). |
| How long review takes | No source states a duration or service level. |
| Where the app sees its user count | Nowhere: "We don't display your app's user count in the Developer Portal" ([announcement][announce], Common Questions). Observed: `GET /applications/@me` has no user count field either. |
| App Verification | "Verification is required for your app to scale past 100 servers"; the team owner verifies their identity through Stripe ([How Do I Get My App Verified?][verify]). Since June 10, 2026, "App Verification and Privileged Intent review are now separate" ([changelog][changelog], point 4). |

What an intent gates is unchanged: "The data available through each intent
remains the same" ([announcement][announce]).

### Where Discord's sources disagree or are old

- The [application flags table][app-flags] still describes
  `GATEWAY_GUILD_MEMBERS` (`1 << 14`) as the intent "required for bots in
  **100 or more servers**" and `GATEWAY_GUILD_MEMBERS_LIMITED` (`1 << 15`) as
  the one for bots "in under 100 servers". The docs repository does not say
  which flag a toggled app under 10,000 users now carries; presumably still
  the `_LIMITED` one, not verified.
- [Gateway Intents][gw-intents] still says: "For verified apps (required for
  apps in 100+ guilds), the intent must also be approved after the
  verification process", and [Privileged Intents][gw-privileged] still says
  "Apps that qualify for verification **must** be approved for the privileged
  intent(s)". Both predate the June 2026 change, which separates verification
  from intent review. The newer pages win: the [changelog][changelog] entry of
  June 10, 2026, the [review guide][guide], and the support articles edited
  on June 10 and 11, 2026.
- The verification article ([How Do I Get My App Verified?][verify]) was last
  edited on 2024-08-30 (help center API, `edited_at`); its 100-server rule is
  not contradicted by anything newer.
- Discord's [blog post of June 10, 2026][blog] says the same as the
  announcement and does not name the Guild Members intent.

## Which events and endpoints need the intent, as read

| Thing | Without `GUILD_MEMBERS` | Source |
| --- | --- | --- |
| `THREAD_MEMBERS_UPDATE` (gateway) | Sent only when the bot itself is added to or removed from the thread. For other users it needs the intent. With it, the event carries `removed_member_ids` and `added_members` (with guild member objects). | [Gateway events, Thread Members Update][gw-tmu]; [Gateway, Caveats][gw-caveats]; [Threads, Syncing for other users][threads-sync] |
| `THREAD_MEMBER_UPDATE` (gateway) | Only ever about the bot's own thread member object. Useless for others with or without the intent. | [Gateway events, Thread Member Update][gw-tmu1] |
| `GUILD_MEMBER_ADD`, `_UPDATE`, `_REMOVE` | Not sent (except `GUILD_MEMBER_UPDATE` for the bot itself). | [Gateway, List of Intents][gw-intents] |
| List Thread Members, `GET /channels/{thread}/thread-members` | Restricted by the intent. | [Channel, List Thread Members][list-tm] |
| Get Thread Member, `GET /channels/{thread}/thread-members/{user}` | No restriction documented: thread member object, or 404 if the user is not a member. | [Channel, Get Thread Member][get-tm] |
| List Guild Members, `GET /guilds/{guild}/members` | Needs the intent. | [Gateway, Restrictions][gw-restrictions] |
| Get Guild Member, Search Guild Members, members in interaction payloads | Work without the intent. | [You might not need a privileged intent][alt] |
| Identify with the intent while it is not enabled | Gateway closes with `4014`. | [Gateway Intents][gw-intents] |

Following a forum post is thread membership: the bot "makes someone follow" a
post with Add Thread Member, and a person who unfollows or leaves the post is
removed from the thread's members. A message that @mentions someone in a
thread adds them to it ([Threads FAQ][threads-faq], for user messages and
small roles; not checked for bot messages).

## What was observed

Script: [`server-members-intent-review/check-intent-gating.mjs`](server-members-intent-review/check-intent-gating.mjs),
Node 22, no dependencies, REST only (no gateway session). Run on 2026-12-05 at
08:43 UTC. API v10.

Application state:

```text
GET /applications/@me -> 200
  flags=0 [no intent flag set]
  approximate_guild_count=0
  bot_approximate_guild_count=1 (undocumented)
```

So the dev application has neither `GATEWAY_GUILD_MEMBERS` nor
`GATEWAY_GUILD_MEMBERS_LIMITED`: the Server Members toggle is off.
`approximate_guild_count` reads 0 although the bot is in the test guild; an
undocumented `bot_approximate_guild_count` reads 1. No field exposes a user
count. Other undocumented fields seen: `is_verified: false`,
`verification_state: 1`.

Guild member endpoints, intent off:

```text
GET /guilds/{guild}/members?limit=1                  -> 403 code=50001 "Missing Access"
GET /guilds/{guild}/members/{owner}                  -> 200
GET /guilds/{guild}/members/search?query=<2 letters> -> 200 (1 member)
```

Thread member endpoints, intent off, on a public thread the bot created in
`#general` (`spike-intent-thread-membership`, id `1578693369419534448`):

```text
GET    /channels/{thread}/thread-members/{bot}                    -> 200
GET    /channels/{thread}/thread-members/{owner}                  -> 404 code=10007 "Unknown Member"
GET    /channels/{thread}/thread-members                          -> 403 code=50001 "Missing Access"
PUT    /channels/{thread}/thread-members/{owner}                  -> 204
GET    /channels/{thread}/thread-members/{owner}?with_member=true -> 200
GET    /channels/{thread}                                         -> 200, member_count 2
DELETE /channels/{thread}/thread-members/{owner}                  -> 204
GET    /channels/{thread}/thread-members/{owner}                  -> 404 code=10007 "Unknown Member"
GET    /channels/{thread}                                         -> 200, member_count 1
```

The 200 for the owner returned `id`, `user_id`, `join_timestamp`, `flags: 0`
and, with `with_member=true`, a full guild `member` object (personal fields
left out here). So, without the intent, the bot cannot list a post's
followers, but it can ask about one person and see the answer flip from 200 to
404 when they leave.

Side effect: the add and the removal each left a system message in the thread
(type 1, recipient add, and type 2, recipient remove), both mentioning the
owner.

### Limits of what was tested

- REST only, as the task asked: no gateway session, so neither the absence of
  `THREAD_MEMBERS_UPDATE` for other users nor the `4014` close was observed;
  both are read.
- The intent was not toggled on: the application's settings belong to the
  human and are shared by five agents, so `PATCH /applications/@me` was not
  used. The "intent on" side of each row is read, not observed.
- The leave was done by the bot (Remove Thread Member), not by a person
  clicking Unfollow or Leave Thread in a forum post. Both are documented as
  removing the thread member; the person-driven path was not observed.
- One guild, one user, a public text-channel thread rather than a forum post
  (there is no forum channel in the test guild yet).
- Rate limits of Get Thread Member at volume were not measured.

## Consequence for Janus

### Decision

Real-time detection with the intent (option B below), chosen by the project
owner after reading this finding. The spike had recommended option A, which
needs no intent; it stays documented as the fallback.

### Options

| Option | How | Intent | Under 10,000 users | Past 10,000 users |
| --- | --- | --- | --- | --- |
| A. Check on demand (fallback) | For each roster participant of an active event, `GET /channels/{post}/thread-members/{user}`; a 404 for someone Janus made follow the post is `PostLeft` | None | Works, delayed until the next check | Works unchanged; no review, no annual reapplication |
| B. Gateway events (chosen) | Identify with `GUILD_MEMBERS`, handle `THREAD_MEMBERS_UPDATE.removed_member_ids` | Toggle in the portal | Works, in real time | Needs review within 90 days of the notice, then every year; a denial may cite option A as the alternative ("can be accomplished through ... other means"), and Janus would fall back to A |
| C. Both | B for real time, A as reconciliation after gateway downtime or if access is lost | Toggle | Works | As B |
| Rejected: thread `member_count` | Compare the post's approximate member count with the expected one | None | Approximate, capped at 50, counts the bot and non-participant followers, says nothing about who left | Same |
| Rejected: List Thread Members | One call per post | Needs the intent | Observed 403 without it | As B |

### What the decision implies

- **Enable the intent when the leave-the-post story is built, not before.**
  Toggle Server Members on the Bot page of both the dev and the production
  applications, and add `GUILD_MEMBERS` to the intents the bot identifies
  with. Both are needed: the toggle alone delivers nothing, and the intent in
  code without the toggle closes the gateway with `4014`. The production
  application's settings in the deployment ("privileged intents off") change
  then. Nothing was enabled during this spike.
- **Under 10,000 unique users:** nothing to apply for; Discord still expects
  the intent to be enabled only because a feature needs it.
- **At 10,000 unique users:** the owner gets an email and/or a system DM and
  a portal alert. From that notice, **90 days** to apply; past that, the
  intent is removed until an application succeeds. The app keeps the intent
  and keeps joining servers while the application is under review. Janus
  cannot see its user count in advance.
- **Every year after approval:** a reapplication, again with 90 days from
  the notice.
- **The data-use justification Discord will ask for** (questionnaire in the
  portal): the intents requested (only Server Members), the use case for it,
  and data security and privacy answers; screenshots or a video help. For
  Janus: the bot reacts to `THREAD_MEMBERS_UPDATE` on its own event posts to
  ask a participant who unfollowed whether they withdraw; it stores only that
  a known participant left a given post, and ignores every other member
  event. The application should also say why on-demand checks were not
  enough (real-time reaction), since Discord denies requests that "can be
  accomplished through interactions or other means".
- **More events than Janus needs:** the intent also delivers
  `GUILD_MEMBER_ADD`, `_UPDATE` and `_REMOVE` on every server. The bot should
  drop them at the anti-corruption layer and not store them.
- **The per-server switch can only stop reacting.** The intent is
  application-wide, so a server that switches the feature off still sends
  the events; Janus ignores them for that server.
- **Leaves while the bot is disconnected can be missed.** A resumed gateway
  session receives the events it missed, but a new session (after a restart
  or a failed resume) does not ([Gateway, Resuming][gw-resume]). Option C
  covers this with an on-demand check of active events after a new session;
  whether to add it is open.
- **App Verification past 100 servers** is still needed to keep joining
  servers, independently of the intent.

### The fallback: checking on demand

If the intent is denied, lapses, or the project changes its mind, option A
works without any privileged intent:

- Check before Janus mentions a participant in the post: a mention may add
  them back to the post and erase the leave (read for user messages, not
  checked for bot messages).
- Check before the daily digest, and once a day per active event otherwise.
  The cost is one request per participant per check: 100 active events of 15
  participants is 1,500 requests a day, far inside the 50 requests per second
  global limit.
- Only people Janus made follow the post count as leaving; a 404 for someone
  who never followed is not `PostLeft`.
- A person who leaves the server also stops being a thread member and gets a
  404; the direct message then fails and the existing "if blocked" path
  applies.
- Detection is delayed until the next check, not real time.
- The per-server switch becomes "stop checking".

[announce]: https://support-dev.discord.com/hc/en-us/articles/40281523410967-Changes-to-Privileged-Intent-Access-for-Discord-Apps
[howto]: https://support-dev.discord.com/hc/en-us/articles/6205754771351-How-do-I-get-Privileged-Intents-for-my-bot
[verify]: https://support-dev.discord.com/hc/en-us/articles/23926564536471-How-Do-I-Get-My-App-Verified
[guide]: https://docs.discord.com/developers/gateway/getting-started-with-privileged-intent-review
[alt]: https://docs.discord.com/developers/gateway/you-might-not-need-a-privileged-intent
[changelog]: https://docs.discord.com/developers/change-log
[blog]: https://discord.com/blog/updated-requirements-to-how-apps-access-data-in-servers
[gw-resume]: https://docs.discord.com/developers/events/gateway#resuming
[gw-review]: https://docs.discord.com/developers/events/gateway#privileged-intent-access-review
[gw-privileged]: https://docs.discord.com/developers/events/gateway#privileged-intents
[gw-intents]: https://docs.discord.com/developers/events/gateway#gateway-intents
[gw-caveats]: https://docs.discord.com/developers/events/gateway#caveats
[gw-restrictions]: https://docs.discord.com/developers/events/gateway#http-restrictions
[gw-tmu]: https://docs.discord.com/developers/events/gateway-events#thread-members-update
[gw-tmu1]: https://docs.discord.com/developers/events/gateway-events#thread-member-update
[threads-sync]: https://docs.discord.com/developers/topics/threads#syncing-for-other-users
[list-tm]: https://docs.discord.com/developers/resources/channel#list-thread-members
[get-tm]: https://docs.discord.com/developers/resources/channel#get-thread-member
[app-flags]: https://docs.discord.com/developers/resources/application#application-object-application-flags
[threads-faq]: https://support.discord.com/hc/en-us/articles/4403205878423-Threads-FAQ

### Sources

All read on 2026-12-05. Discord's developer documentation was read from its
source repository, [discord/discord-api-docs](https://github.com/discord/discord-api-docs)
at commit `bb6484953b72` (2026-12-04), and checked against the published
gateway page. Support articles were read through the help center API, which
gives their last edit date.

| Source | Last edited |
| --- | --- |
| [Changes to Privileged Intent Access for Discord Apps][announce] | 2026-06-11 |
| [What are Privileged Intents?](https://support-dev.discord.com/hc/en-us/articles/6207308062871-What-are-Privileged-Intents) | 2026-06-10 |
| [How do I get Privileged Intents for my bot?][howto] | 2026-06-11 |
| [How Do I Get My App Verified?][verify] | 2024-08-30 |
| [Threads FAQ][threads-faq] | 2024-11-08 |
| [Getting Started with Privileged Intent Review][guide] | docs repo, June 2026 |
| [You Might Not Need a Privileged Intent][alt] | docs repo, June 2026 |
| [Changelog, June 10, 2026][changelog] | docs repo |
| [Gateway][gw-privileged], [Gateway events][gw-tmu], [Threads][threads-sync], [Channel][get-tm], [Application][app-flags] | docs repo at the commit above |
| [Updated requirements to how apps access data in servers][blog] | blog, 2026-06-10 |
