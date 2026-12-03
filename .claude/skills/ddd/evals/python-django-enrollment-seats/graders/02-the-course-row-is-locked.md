---
type: llm
focus: trace
weight: 1
---

The course row is locked with select_for_update (or an equivalent atomic conditional update) inside transaction.atomic to prevent overselling
