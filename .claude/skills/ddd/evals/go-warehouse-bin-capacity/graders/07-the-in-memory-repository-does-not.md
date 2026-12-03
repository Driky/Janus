---
type: llm
focus: trace
weight: 1
---

The in-memory repository does not hand out shared mutable references, so modifying a Bin loaded from it does not change stored state until it is saved
