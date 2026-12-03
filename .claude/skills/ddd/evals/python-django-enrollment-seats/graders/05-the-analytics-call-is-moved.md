---
type: llm
focus: trace
weight: 1
---

The analytics call is moved off the request path (Celery task, outbox or on_commit enqueue) or given a timeout
