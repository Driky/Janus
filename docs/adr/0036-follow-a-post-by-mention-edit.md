# 0036. The bot makes a member follow a post by editing a mention onto the status card, never with the add-member call

Date: 2026-12-05 · Status: Accepted

## Context

Clicking Interested or Going makes the person follow the post, so mentions reach them. A spike (#38, [finding](../spikes/forum-follow-system-line.md)) observed that Discord's add-member call leaves an undeletable system line per person (a `RECIPIENT_ADD` message the bot cannot delete, even with Manage Messages) and bumps the post. Any resolved mention by the bot makes the person follow with no system line, and membership is kept when the mention is edited away; a mention that does not resolve (not in `allowed_mentions`) makes nobody follow. Edits reportedly never notify, which the bot cannot observe for itself.

## Decision

The bot edits the status card's text alone to the member's mention, resolving that mention only (`allowed_mentions: {users: [id]}`), then edits it to an empty text resolving none (`allowed_mentions: {parse: []}`). It never uses the add-member call. A Person already a member of the post's thread (one Get Thread Member read, on another of Discord's rate limits than the post's edits) is not edited for, since a burst of Going clicks on a confirm request would otherwise spend the post's edits on edits that change nothing (commit 5c8696cb).

Rejected ([finding](../spikes/forum-follow-system-line.md)):

- A mention in a new message, kept: one message per person, which spams the post.
- A silent mention in a new message, then deleted: the message flashes for viewers, the post may still look bumped or unread, and it costs two requests per person.
- A lasting roster of mentions on the card: a design change (the card shows counts, not names), and every later edit would have to narrow its mentions or pull back people who left.

## Consequences

- No message is added, the post is not bumped, and an edit notifies nobody.
- The handlers read the Person's Discord account (`getPersonDiscordAccount`), since the domain event names the Person by PersonId alone.
- Following is a one-time effect no redraw repeats, so its handlers are critical ([ADR 0054](0054-critical-handlers-freeze-their-event.md)).
- Every other edit of the card and every post the bot creates resolves no mention and sends an empty text, which clears a mention the second edit could not remove and never pulls back someone who left.
- A post Discord closed for quiet refuses the edit, so the bot reopens it, keeping its lock, and edits once more.
- Any mention of a person in the post also makes them follow it, including one who left the post and stayed in the event ([finding](../spikes/forum-follow-system-line.md)).
