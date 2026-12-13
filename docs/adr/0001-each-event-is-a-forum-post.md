# 0001. Each event is a post in one locked forum channel per Discord server

Date: 2026-12-03 · Status: Accepted

## Context

A group of friends plans its events inside its Discord server, and almost everything is done with buttons and private replies. Each event needs one public place where its state shows and its participants talk. A Discord forum channel holds posts, each a thread of messages, and its tags can label a post. The spike on #40 found that a forum can be locked so that only the bot creates posts and sets tags while members still reply, react, follow posts and add people to them ([finding](../spikes/forum-bot-only-posts.md)).

## Decision

Each Discord server has one forum channel for Janus, which a Discord server admin picks with `/setup`. Each event is a post in it, whose first message is a live status card, edited in place; tags show the event's status; a pinned "Start here" post from the bot holds the New event and My to-do list buttons. The forum is locked: `@everyone` is denied Send Messages, every tag is moderated, a tag is required on every post, and the bot has its own overwrite.

## Consequences

- An event can be drafted only in a Discord server with a forum channel, since an event drafted elsewhere could never be published.
- Publishing fixes the event's forum for good, so a later `/setup` that picks another forum does not move its post; the forum picked before stays locked and keeps its Start here post.
- The invite link asks for Manage Channels and Manage Roles to lock the forum ([ADR 0042](0042-bot-install-permissions.md)).
- The bot holds no state, so it finds the Start here post, and an event post it could not record, in Discord ([ADR 0006](0006-bot-holds-no-state.md), [ADR 0051](0051-find-event-posts-by-marker-and-sweep-duplicates.md)).
- Status card redraws are bound by a forum post's edit rate limit ([ADR 0008](0008-batch-status-card-edits-per-card.md), [finding](../spikes/status-card-edit-rate.md)).
- Mentions in the post reach those who follow it, and the bot makes people follow it by a mention edit ([ADR 0036](0036-follow-a-post-by-mention-edit.md)).
- Every post is visible to everyone with access to the channel, so private events are not supported in v1.
