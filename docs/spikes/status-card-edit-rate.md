# Spike: rate limits on frequent status-card edits

Dec 5, 2026

**Answer.** Discord limits message edits per channel, and a forum post is a channel of its own: every message the bot edits in one post shares one bucket that holds 5 edits and refills at 1 edit per second. Sending and reading messages have buckets of their own, and other posts do not touch it. The safe rate for a status card is **one edit every 2 seconds at most** (half the refill rate), with every edit the bot makes in one post staying under 1 per second together. The batching window is therefore **2 seconds per card**: the first change after a quiet spell is published at once, changes during the window collapse into one edit at its end, the card is rendered from the current state when the edit is sent (latest state wins), and at most one edit per card is in flight. A bot-wide cap of **10 card edits per second** keeps many busy cards far from the global 50 per second. A 429 has to be avoided rather than handled: Nostrum 0.10.4 answers a per-route 429 by pausing every REST request of the bot, interaction replies included, for the bucket's full `X-RateLimit-Reset-After` (4.2 to 4.7 seconds observed), longer than the 3 seconds Discord gives an interaction reply.

Everything under "Observed" was measured with the dev bot in the test guild on 2026-12-05 between 08:44 and 08:51 UTC. "Read" marks what comes from Discord's documentation or Nostrum's source, and "Inferred" what follows from both without being observed.

## Prototype

[`status-card-edit-rate/measure.mjs`](status-card-edit-rate/measure.mjs), Node 22 with no dependencies, needs only `DISCORD_BOT_TOKEN` and `DISCORD_TEST_GUILD_ID`:

| Command | What it does |
| --- | --- |
| `node measure.mjs text [channelId]` | Posts two cards in `#general` (or the given text channel) and a third in a new public thread `spike-edit-thread`, then runs the suite below |
| `node measure.mjs forum` | Creates the forum channel `spike-edit-forum` if missing (needs Manage Channels), a post `spike-edit-post-a` with a reply, and a post `spike-edit-post-b`, then runs the same suite on the posts' starter messages |
| `node measure.mjs many` | Edits the starter messages of four posts `spike-edit-busy-post-1` to `4` (created in `spike-edit-forum` if missing) at the same time, five edits each |

The suite, all driven by the response headers: drain a full bucket until `Remaining` is 0, then edit past it until the deliberate 429; alternate edits on two cards of one channel until empty, then edit the second card until a 429; two edits, one message sent in the same channel, one more edit, then one read; drain the card's bucket and edit a card in another channel; edit at the measured refill interval for 20 edits, then at 0.8 times it until `Remaining` reaches 0. Every response goes to stdout as one JSON line (route, status, the `X-RateLimit-*` headers, the body of a 429). The script never sends more than 10 requests per second, waits out every `retry_after`, stops on a global 429, and allows itself two deliberate 429s per run.

Behind an HTTPS proxy, run it with `NODE_USE_ENV_PROXY=1` (and `NODE_EXTRA_CA_CERTS` if the proxy re-signs TLS).

The raw logs are in [`status-card-edit-rate/logs/`](status-card-edit-rate/logs/): `text-run2`, `forum-run1` and `many-run2` are the runs this finding quotes. `text-run1` came from a first version of the script that edited only once past the limit and paced at intervals derived from the first `Reset-After` (200 and 400 ms), which turned out to be the wrong model; `many-run1` came from a version that edited the four cards one after the other and only reached 2 edits per second. Both agree with the rest and are kept because they hold one of the five 429s.

## Observed

### Bucket size and refill

`PATCH /channels/{channel}/messages/{message}` on a card in `#general`, starting from a full bucket (`text-run2`):

| Time (UTC) | Request | Status | Limit | Remaining | Reset-After | Bucket |
| --- | --- | --- | --- | --- | --- | --- |
| 08:46:59.805 | edit card A | 200 | 5 | 4 | 1.000 | `91732e55…` |
| 08:46:59.996 | edit card A | 200 | 5 | 3 | 1.818 | `91732e55…` |
| 08:47:00.169 | edit card A | 200 | 5 | 2 | 2.641 | `91732e55…` |
| 08:47:00.366 | edit card A | 200 | 5 | 1 | 3.114 | `91732e55…` |
| 08:47:00.944 | edit card A | 200 | 5 | 1 | 3.862 | `91732e55…` |
| 08:47:01.210 | edit card A | 200 | 5 | 0 | 4.567 | `91732e55…` |
| 08:47:01.532 | edit card A | **429** | 5 | 0 | 4.236 | `91732e55…` |
| 08:47:02.220 | edit card A, after `retry_after` | 200 | 5 | 0 | 4.597 | `91732e55…` |

The full bucket hash is `91732e5541d1600fc18d118a7a481786`. This is not a fixed window that resets after `Reset-After`: a fresh bucket answers `Reset-After: 1.000`, each edit adds about one second to it, the passing time takes it back down, and `Remaining` is `floor(5 - Reset-After)`. That relation holds for all 226 successful sends and edits in the five logs. The bucket holds 5 edits and gives one back every second; `Reset-After` is the time until it is full again, at most 5 seconds. The 429 came when an edit would have pushed `Reset-After` past 5.

Pace runs on a full bucket confirm the refill rate:

| Run | Interval | Edits | Lowest Remaining |
| --- | --- | --- | --- |
| `text-run2`, `#general` | 994 ms | 20 | 3, steady from the second edit on |
| `text-run2`, `#general` | 795 ms (1.26 per second) | 16, stopped at 0 | 0 |
| `forum-run1`, post starter | 1012 ms | 20 | 3, steady |
| `forum-run1`, post starter | 810 ms (1.23 per second) | 17, stopped at 0 | 0 |

One edit per second can go on forever; anything faster spends the burst of 5 and then gets refused.

### Per channel, not per message

Alternating edits on card A and card B in `#general` (`text-run2`): Remaining went 4 (A), 3 (B), 2 (A), 1 (B), 0 (A), with the same bucket hash; one more edit of card B still fitted (0.2 of an edit had come back meanwhile) and the next one got a 429. The same sequence on a forum post's starter message and a reply in that post (`forum-run1`) went 4, 3, 2, 1, 1, 0 and ended in a 429 on the reply. The bucket belongs to the channel: two messages edited in one channel or one post share it.

### Sending and reading have their own buckets

Two edits, one message sent in the same channel, one more edit (`text-run2`, same in `forum-run1`): the edits read Remaining 4, 3, 2 with no gap, while `POST /channels/{channel}/messages` answered from bucket `62df3a8b…` with Remaining 4 of 5, and `GET /channels/{channel}/messages/{message}` from bucket `d2d6d106…` with Remaining 4 of 5. Sending follows the same shape as editing (a fresh bucket answers `Reset-After: 1.000`, Remaining is `floor(5 - Reset-After)`), so it also allows 5 in a burst and 1 per second, separately.

### Threads and forum posts are channels of their own

- Right after draining card A's bucket in `#general` to 0, an edit of a card in the public thread `spike-edit-thread` got 200 with Remaining 4 and Reset-After 1.000: a fresh bucket, although the hash was the same `91732e55…`.
- In the forum, draining the starter message of post A and then editing the starter message of post B gave the same result: 200, Remaining 4. Posts of the same forum do not share edits.
- The starter message of a forum post is edited with `PATCH /channels/{post}/messages/{post}` (its id is the post's id) and behaves exactly like a message in a text channel: limit 5, 1 per second, same hash, a 429 past it.

### Several busy cards at once

`many-run2`: four posts, each starter message edited five times in a row, all four at once. 20 edits in 2.25 seconds (8.9 per second for the bot), all 200; each card ended with Remaining 1. No limit across channels showed up at that rate.

### What a 429 looks like

All five 429s (one in `text-run1`, two in `text-run2`, two in `forum-run1`) had the same shape, for example:

```json
{
  "at": "2026-12-05T08:47:01.532Z",
  "method": "PATCH",
  "route": "/channels/1578565554179018794/messages/1578694154613948469",
  "status": 429,
  "headers": {
    "x-ratelimit-limit": "5",
    "x-ratelimit-remaining": "0",
    "x-ratelimit-reset-after": "4.236",
    "x-ratelimit-bucket": "91732e5541d1600fc18d118a7a481786",
    "x-ratelimit-scope": "user",
    "retry-after": "5"
  },
  "body": { "message": "You are being rate limited.", "retry_after": 0.3, "global": false }
}
```

- Scope is `user`, never `shared` or `global`; there is no `X-RateLimit-Global` header and `global` is false.
- The body's `retry_after` (0.3 to 0.696 seconds) is the time until one edit fits again. `X-RateLimit-Reset-After` (4.196 to 4.696) is the time until the bucket is full. The `Retry-After` header said 5 every time, apparently the size of the bucket rather than the wait.
- An edit sent after `retry_after` succeeded each time.

## Read in Discord's documentation

From [Rate Limits](https://discord.com/developers/docs/topics/rate-limits) (now served at `docs.discord.com/developers/topics/rate-limits`):

- Limits are counted per top-level resource (`channel_id`, `guild_id`, webhooks): "a limit hit on `/channels/1234` doesn't affect `/channels/9876`". This matches the per-channel bucket observed, and a thread or forum post has its own `channel_id`.
- `X-RateLimit-Scope` comes only with a 429: `user` (per bot), `global`, or `shared` (per resource, and not counted against the bot).
- "All bots can make up to 50 requests per second to our API", independently of per-route limits, and "Interaction endpoints are not bound to the bot's Global Rate Limit".
- 401, 403 and 429 responses count as invalid requests, and 10,000 of them in 10 minutes get the IP banned for a while (`shared` 429s excepted).
- "Rate limits should not be hard coded into your app": the numbers above are what Discord answered on 2026-12-05 and can change, so the bot reads them from the headers through Nostrum and the batching window keeps a margin.

From [Receiving and responding to interactions](https://discord.com/developers/docs/interactions/receiving-and-responding): the first reply to an interaction must be sent within 3 seconds.

## Read in Nostrum 0.10.4's ratelimiter

`apps/bot/deps/nostrum/lib/nostrum/api/ratelimiter.ex`, the only path from `Nostrum.Api` to Discord's REST API; one ratelimiter process per node.

- **Its own bucket keys.** `get_endpoint/2` (line 1076) keeps the channel id and replaces other ids by `_id`, so every edit in one channel lands in `/channels/{channel}/messages/_id`, which matches Discord's per-channel bucket. The key ignores the method (only `DELETE` of a message is kept apart), so a `GET` of a message shares the key with its `PATCH`, while Discord counts them in two buckets. Nostrum never reads `X-RateLimit-Bucket`.
- **A fixed-window model.** The first request of a key goes alone; Nostrum stores the `Remaining` of its answer, counts it down itself for the requests it releases, and starts a timer for that answer's `Reset-After` (line 817); later answers do not update the count (line 838). When the timer fires the key is dropped and the next request goes alone again.
- **Every request waits in line.** Requests queue in order per key, with no bound and no merging. Edited on every vote, a card would get every intermediate state, one per second, minutes late in a busy poll.
- **Its own count of 50 requests per second** for the whole bot (line 213), interaction replies included.
- **A 429 never reaches the caller.** The request is put back in the queue and sent again (line 727). The caller only sees a slow answer.
- **A per-route 429 pauses the whole bot.** A 429 with `X-RateLimit-Scope: user` and `Remaining: 0`, which is exactly what an edit past the limit returns, is read as the bot's user limit (line 1053): the ratelimiter enters its `global_limit` state for `X-RateLimit-Reset-After` (line 858) and postpones every request in the meantime (line 952), interaction replies included. Observed values put that pause at 4.2 to 4.7 seconds, against a `retry_after` of 0.3 to 0.7. If the 429 hit the first request of a key, Nostrum also holds that key for 10 more seconds (line 222).

**Inferred:** on its own, Nostrum does not exceed the edit bucket. The first answer on a fresh bucket says 4 remaining with a 1-second timer, Nostrum releases 4 more edits (the burst of 5), and the next lone request after the timer still fits, since the refill and the round trip leave room; `Remaining` is rounded down, so trusting it is safe. This was reasoned from the code and the observed bucket, not run, since the spike must not run the bot. A 429 on card edits can still come from three places: a second process using the same token on the same channel (for example old and new bot containers overlapping during a deploy), a `GET` of the card through Nostrum mixing the read bucket's count into the edit key, or a change of the limits on Discord's side.

## Recommendation for the bot

1. **One coalescer per card, ahead of Nostrum.** A domain event that touches a card only marks the card as changed. If the card has not been edited for 2 seconds, the edit goes out at once; otherwise it is scheduled for 2 seconds after the previous edit started. When it goes out, the card is rendered from the current state (read from the server then), not from the event that triggered it, so the latest state wins and every change made during the window is in it. At most one edit per card is in flight; a change that arrives meanwhile is picked up by the next one. An edit whose rendered content equals the last one sent is skipped, which also absorbs the events the outbox delivers twice.
2. **Safe rates.** Per card: one edit every 2 seconds at most (0.5 per second). Per post: the card plus anything else the bot edits in that post together stay under 1 per second; in practice the card is the only message edited often, since private cards are edited through the interaction webhook routes, which are not in the post's bucket. Sending messages in the post (mentions, digests) does not count against edits. The 2-second window keeps half of the refill rate spare, so two overlapping bot processes still stay within it, and the burst of 5 stays full for the rare extra edit.
3. **Bot-wide cap.** At most 10 card edits per second across all cards, a fifth of the global 50; cards waiting for a slot go out oldest change first. Because each card has at most one pending edit, a burst of events across many cards becomes a short, bounded backlog (20 busy cards are exactly at the cap; with more, each card's delay grows by about one second per 10 waiting cards), and the rest of the 50 per second stays free for interaction replies, mentions and digests.
4. **On a 429.** None is expected; treat one as a bug to look into. Nostrum retries it by itself, so the coalescer must not add a retry of its own: it sees a slow edit, keeps collapsing changes, and sends the next edit when this one returns. Nostrum logs a warning (`Requeueing request ... due to 429`, `Hit user limit ...`). An error that does come back (`{:error, {:connection_died, _}}`, a 404 for a deleted card) leaves the card marked as changed for the next window and is logged.
5. **Never read the card through Nostrum.** The bot keeps the card's message id and renders from server state; a `GET` on the card's route would share Nostrum's key with the edits (see above).

Rejected: a 1-second window, the refill rate itself, leaves no room for a second process or another edit in the post, and the first 429 would freeze every interaction reply of the bot for up to 5 seconds. A 5-second window would never even reach the burst, but makes the public card lag far behind a click; the person who clicked already gets a private reply at once, so 2 seconds of lag on the public card is acceptable. A plain debounce (wait until changes stop) was rejected too: a busy poll never stops changing, so the card would not update at all until it did.

## Limits of what was tested

- One guild, one bot, a few minutes on 2026-12-05. Discord can change limits without notice; the bot must rely on the headers (Nostrum does) and the margin above, not on the numbers.
- Content-only edits of short messages. Status cards will carry embeds and components; nothing suggests the payload changes the bucket, but it was not measured.
- The guild is not a Community server and has two members. Larger guilds were not tested.
- The global limit was not approached on purpose: the token was shared with four other agents. The bot reached 8.9 requests per second at most.
- Nostrum's behaviour was read in its source, not run against Discord.
- Edits of messages older than a few minutes, archived posts and locked posts were not tested.

## Consequence for the design

- The Architecture line "Status card edits: batched over a few seconds" becomes the rule above: coalesced per card over 2 seconds, latest state wins, one edit in flight, at most 10 card edits per second for the bot.
- A forum post being its own channel is good news: busy events do not slow each other down; only the global 50 per second is shared.
- Follow-up candidates: the card coalescer itself (with tests for the window, the in-flight rule and the skip of unchanged content) in the status-card story; what the bot does when a card's message was deleted (404); whether Coolify keeps the old and new bot containers running together during a deploy, which this recommendation tolerates but which also means two gateway sessions handling the same events.
