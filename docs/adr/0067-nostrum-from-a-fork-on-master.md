# 0067. The bot depends on a fork of Nostrum's master that keeps a form's Label and its values

Date: 2026-12-14 · Status: Accepted

## Context

The Open date poll form has a Poll settings field, a checkbox group (#85). Discord takes a checkbox group in a form only inside a Label (component type 18), and hands the answer back as the Label's `component`, with the boxes checked under its `values`. Nostrum 0.10.4, its latest release (March 2025), predates both components: `Nostrum.Struct.Component.to_struct/1` keeps only the keys its struct declares, so both are dropped and the bot cannot read the box. Upstream has an open issue (Kraigie/nostrum#707) and an unmerged pull request (Kraigie/nostrum#703), which adds `component` but not `values`, and no release since. Forking Nostrum was rejected once, for the member's permissions, which the bot could work out another way ([ADR 0041](0041-discord-server-admin-read-per-interaction.md)); what a member checked in a form it cannot.

## Decision

The bot depends on a fork, `Driky/nostrum`, pinned by its commit: upstream's master with two commits on top that keep a Label's `component` and the `values` picked in it (#184): one in `Nostrum.Struct.Message.Component`, the struct a submitted form's components are decoded into, which is the one the bot reads, and one in `Nostrum.Struct.Component`. Master rather than the 0.10.4 tag, to get what was merged since. Master is 0.11.0-dev, which changes how a bot runs, so the bot moves to it:

- The bot supervises Nostrum's bot itself (`Bot.Discord.Infrastructure.NostrumBot`), with its consumer, the guilds intent and its token, which is the bot's own setting (`:bot`, `:discord_bot_token`) and no longer Nostrum's.
- The consumer is a module Nostrum calls, no longer a process: it ignores the gateway events it has no use for.
- Nostrum answers a call Discord answered with no body with `:ok`, where 0.10 answered `{:ok}`: the adapter (`NostrumApi`) keeps the shape the Discord API port describes, so no caller changed.
- The health check walks the shard sessions from the bot's supervisor, found in Nostrum's registry of bots.

## Considered options

- The same commit on top of the 0.10.4 tag: no migration, but none of the work merged since either.
- Copying Nostrum into the repository as a path dependency: nothing outside the repository, at the price of about 200 third-party files in its history.
- A text field in place of the checkbox group: works with the release, but is not the form the design describes.

## Consequences

- One bot runs, so Nostrum finds it for every call, whichever process makes it: the domain event handlers and the status card edits name no bot. A second bot in the same VM would need each call to name its own.
- Nostrum depends on `dave`, a precompiled native library for voice encryption, which the bot never calls but the release loads: the image downloads it for its architecture when it builds, checked against the SHA-256 its Hex package carries, and the builder needs git for the fork.
- The test suite starts no Nostrum, so it proves neither the start, the gateway nor the REST calls: a change of the pinned commit is checked by running the bot against Discord.
- Back to a Hex release once one keeps a Label's component and values; until then the fork is rebased by hand to take upstream's fixes.
