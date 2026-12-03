---
tags: [skill-creator]
max_turns: 40
timeout_seconds: 900
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Bash]
---

We're building a subscription billing app in Elixir (Phoenix + Ecto, Postgres). I need the subscription part of the domain: plans with a price and billing period (monthly/yearly), subscriptions that can be renewed (charge the card through a PaymentGateway behaviour, extend the period end) or cancelled. When a renewal succeeds we want to email the customer and push a metric. The renewal runs from an Oban job and from an admin LiveView button, and the LiveView wants to show progress as it goes. Write the modules and tests as files under lib/ and test/. Don't run mix.
