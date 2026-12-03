---
type: llm
focus: trace
weight: 1
---

The welcome email and analytics side effects are dispatched via transaction.on_commit (or an outbox), never before the transaction commits
