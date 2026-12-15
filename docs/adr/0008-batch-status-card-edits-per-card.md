# 0008. Batch status card edits per card under a shared request budget

Date: 2026-12-03 · Status: Accepted

The first design batched status card edits "over a few seconds to stay inside Discord's rate limits" (commit c5f68d86). The rule took its present form in three steps: per card over 2 seconds, latest state wins, after the rate limit spike (commit 28a041f7, 2026-12-05, #42); as built, with a cap for the whole bot (commit aede8c71, 2026-12-10, #68); and under a shared request budget taking turns across Discord servers (commit a712f59a, 2026-12-10, #164).

## Context

The status card is edited on every change to an event's counts, its date poll's tally or its place. Discord lets a channel, so each forum post, take a burst of 5 edits, then 1 per second, and Nostrum answers a 429 by pausing all the bot's requests, interaction replies included, for up to 5 seconds, longer than the 3 seconds Discord gives an interaction reply ([finding](../spikes/status-card-edit-rate.md)). Nostrum also queues every request of a route in order, with no merging, so a card edited on every change would get every intermediate state, one a second, minutes late in a busy poll ([finding](../spikes/status-card-edit-rate.md)). A 429 must therefore be avoided, not handled.

## Decision

Status card edits are batched per card, latest state wins. A change only marks the card as changed, and its handler returns at once, since the stream handles one stream message after the other and a handler that waited for the edit could never let changes collapse. A card with no redraw started in the last 2 seconds is redrawn at once, otherwise one window after its previous redraw started: a throttle rather than a debounce, so a card that keeps changing is still redrawn, where a debounce would hold it back until the changes stop. The redraws share a budget of 20 Discord requests a second, 40 percent of the global 50, since interaction endpoints are not bound to the global limit and the other 30 serve mentions, digests and the bot's other writes. When the budget is short, Discord servers take turns, round robin, oldest change first within one.

Rejected ([finding](../spikes/status-card-edit-rate.md) unless noted):

- A 1-second window, the refill rate itself: no room for a second process or another edit in the post, and the first 429 would freeze every interaction reply for up to 5 seconds.
- A 5-second window: the public card would lag far behind a click; 2 seconds is acceptable since the person who clicked gets a private reply at once.
- A debounce: a busy poll never stops changing, so the card would not update until it did.
- The spike's cap of 10 card edits a second: once a redraw costs one request (#163), the budget can be counted in requests and set at 20 (#164).
- A cap on redraws in flight (3, a guess with nothing measured behind it): one Discord server whose routes Nostrum slowed could hold every slot and delay every other server's cards; the budget replaced it (#68, #164).
- Adding the Discord server to `RosterChanged` so the round robin knows it: a contract change, and the Participation aggregate that records it does not hold the Discord server; the edits learn it from the redraw instead, which reads the event anyway (#164).

## Consequences

- One Discord server's burst delays another's cards by no more than its fair share. 20 requests a second keep about 40 constantly busy cards at full speed; beyond that each card is redrawn about every (busy cards / 20) seconds, always with the latest state (#164).
- A card whose Discord server is not yet known (its first redraw since the bot started) waits in a lane of its own, so right after a deploy a burst of cards shares that lane for their first redraw (#164).
- A redraw changing the counts, the tally or the place edits the status card alone, one Discord request, rather than drawing the whole post (about 5 requests); a post Discord closed for quiet is reopened on the refused edit, not read first (#163). The drawing of the whole post by Refresh or Publish runs outside the budget, as publishing does, since only an organizer's click triggers it.
- A redraw reads the event again after its edit, since it may have read it before a cancel: the post it reopened may be the one the cancel's run closed, and an edit of the open post may land after the cancel's run edited the card and before that run closes the post, leaving the old status under the Cancelled tag. A date set or a date poll closed meanwhile is caught by the same read: the card would go on asking for votes, with no later domain event sure to redraw it.
- A redraw for changes to the place alone never draws a missing post: a draft's place is set before its publishing, so a bot behind on the stream can read its `PlaceSet` once it is published and before it handles its `EventPublished`, and the redraw leaves the post to publishing's handler rather than race it to create one.
- Following the post on a click edits the card's text outside the budget and the window, since its handler must know whether the follow happened ([ADR 0036](0036-follow-a-post-by-mention-edit.md)).
- A redraw reads the event when it runs, so it never shows stale counts; every redraw edits the card, even one that looks unchanged, since reading it first would share Nostrum's rate limit key with edits. Skipping an unchanged card, as the spike proposed, was dropped: other writers (Refresh, Publish, a second bot during a deploy, a killed redraw's queued request) edit the card without the edits knowing, so a skip could leave it stale (#68). Nor is a skip needed against a domain event delivered twice, which the stream already drops.
- A failed redraw is logged and counted, not retried: the spike's "stay marked for the next window" would retry a lasting failure every 2 seconds for ever (#68), and updating the card already runs once more after a failure that may pass. Marks live in memory only, so a change marked but not redrawn when the bot stops waits for the next change or Refresh: a known, accepted gap, with no flush on shutdown (#68).
- The redraws of a Discord server whose routes Nostrum slows delay only that Discord server's cards, never the starts of another's: Nostrum queues each route's requests apart, a forum post's edits on a key of their own, so a slow route delays only the requests behind it.
- The budget may be briefly exceeded, since a redraw's requests beyond the first are charged when it ends; reserving the worst case up front would waste most of the budget (#164).
- Several bot instances, not built, would need one shared rate limiter.
