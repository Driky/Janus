---
name: question-protocol
description: Structured clarification protocol before starting any implementation. Use when requirements are ambiguous, when starting a story or task with open decisions, or whenever you are about to ask the user more than one question. Ensures all questions are surfaced up front and discussed one by one.
user_invocable: true
---

# question-protocol

Ask questions to remove all ambiguities or offer choices when applicable.
When asking questions: first print all questions, then ask them one by one so
they can be discussed in a focused manner.

## Rules

1. **Print the full numbered list first.** Every open question or decision, in
   one message, before discussing any of them.
2. **Then ask them one by one** using the AskUserQuestion tool, in list order,
   so each gets focused discussion.
3. **When presenting choices, give implications.** For each option state what
   we are sacrificing and to gain what.
4. **Do not start implementing until all questions are answered.** No code, no
   branches, no commits while questions remain open.
5. **Track unanswered questions across rounds.** If discussion spawns new
   questions or skips one, do not forget the unanswered questions of the
   original question list. Re-print the remaining open items after each
   answered question if the list has drifted.
6. **Explanations go in a normal message, not inside the question tool.** Any
   background the user needs to choose (comparisons, trade-offs, findings) is
   printed as chat text before the AskUserQuestion call; text that only lives
   in the tool call's reasoning is invisible to the user.
