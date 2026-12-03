---
name: claude-formatting
description: Writing-style rules for ALL output - commit messages, pull request titles and bodies, code comments, docs, and chat replies. Apply whenever producing prose that will be committed, posted, or shown to the user.
user_invocable: true
---

# claude-formatting

## The em-dash rule

Never use the em-dash character. Do NOT naively substitute it with "-" or ";".
Restructure the sentence so it does not need it: split into two sentences, use
a colon, use parentheses, or reorder the clause.

Applies to ALL written output: commit messages, pull request titles and
bodies, code comments, docs, and replies in chat.

## Attribution

Do not add Claude authoring attribution anywhere (commit messages, pull
request bodies). Repos set up with the `hooks-setup` skill carry a commit-msg
hook that strips it from commits as a backstop, but do not rely on the hook:
write without attribution in the first place, and remember the hook does not
cover pull request bodies and is absent in repos that were never set up.

## Pull request bodies

The shape of a pull request body (sections, length, exclusions) is owned by
the `pr-format` skill. Invoke it alongside this one whenever writing a body.
