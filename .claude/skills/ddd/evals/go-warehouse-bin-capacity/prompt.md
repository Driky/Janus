---
tags: [skill-creator]
max_turns: 40
timeout_seconds: 900
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Bash]
---

Go 1.27 project for our warehouse management system. I need the core domain for storage bins: a bin has a location code like A-03-2, a max capacity in units, and holds stock lines (SKU + quantity). Operators put stock in and pick stock out, and a bin must never go over capacity or below zero for a SKU. We also need to move stock between two bins. Please write the domain package, the repository interface and an in-memory implementation, and tests. Just write the .go files, don't worry about running them.
