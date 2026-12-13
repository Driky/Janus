# 0055. An autocomplete is answered with its choices only and resolves no Person

Date: 2026-12-11 · Status: Accepted

## Context

Discord sends an autocomplete on each keystroke and takes one response to it within 3 seconds. Every other interaction resolves the acting Person ([ADR 0044](0044-acknowledge-resolve-then-work.md)), which can register a Person. The first autocomplete came with `/event view`, which suggests events as a member types a name (#82).

## Decision

An autocomplete goes through the same runner and log, but is answered with its choices only: that response is its acknowledgement and its whole answer, and no Person is resolved for it, since resolving on every keystroke would register Persons and write to the server per key, and the command's own run resolves the Person anyway. Its read names the member by Discord user ID and registers nobody, a bot-only read, as `getNewEventDefaults` is, since an autocomplete happens before any resolution (#82). The read has no side effect and a timeout that keeps it within the 3 seconds (1.5 seconds, #82).

## Consequences

- When the read fails, times out or crashes, the autocomplete is answered with no choice, and the bot logs why, never the text typed.
- A test walks every option marked for autocomplete and checks it is answered with no Person resolved and no work; the design, `apps/bot/AGENTS.md` and the guard over the compiled code name it as the one exception (#82).
- An option the bot suggests nothing for is left unanswered, as an unknown command is, so a newer bot answers it during a rolling deploy; members see Discord's "loading options failed" meanwhile (#82).
