---
name: pr-format
description: Structure and length rules for pull request bodies - Why, How, Where to look, optional Known open findings, 10 to 20 lines. Use whenever writing or rewriting a pull request description, together with the claude-formatting skill which owns the prose rules.
user_invocable: true
---

# pr-format

A pull request body is read by a human in under a minute. It answers three questions, in order, then stops. The `claude-formatting` skill owns the prose rules (no em-dashes, no attribution); this skill owns the shape. Invoke both before writing a body.

## The three sections, in this order

### Why

The problem or goal, in 2 to 4 sentences. What was wrong or missing, and for whom. No narrative of how the work was done, no restating of the title.

### How

The approach in plain words. Short bullets are fine. Name the mechanism, not the files ("validation moves from the view into the serializer", not a file-by-file walk). The diff already lists files; do not repeat it.

### Where to look

The 1 to 3 spots a reviewer must read first: the risky, non-obvious, or hard-to-reverse parts. One bullet each, with a file path and a one-line reason ("the migration drops a column, check the backfill order first"). If nothing in the change deserves special attention, say so in one line rather than inventing an entry.

## Optional section

### Known open findings

Only when the review loop left findings unfixed. One bullet each: what it is and why it was left open. Omit the heading entirely when there is nothing to list.

## Length and exclusions

- 10 to 20 lines total. Past 25 lines the How section is doing the diff's job.
- No commit list, no test transcript, no checklist boilerplate.
- No process references (ticket IDs, acceptance-criteria numbers, story numbers) anywhere in the body. Link the issue in the title or through the platform's linking feature instead.
- Headings are the only bold text. No headings deeper than the four above.

## Template

```markdown
## Why

<2 to 4 sentences>

## How

- <mechanism>
- <mechanism>

## Where to look

- `path/to/file.py`: <one-line reason>
- `path/to/other.ts`: <one-line reason>

## Known open findings

- <finding and why it stays open>
```
