---
tags: [skill-creator]
max_turns: 40
timeout_seconds: 900
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Bash]
---

Our Django 5.2 app (python 3.11, celery for background jobs) has a courses app. Enrollment is currently done in a DRF view: it checks course.enrollments.count() < course.max_seats, creates the Enrollment, then sends the welcome email via a celery task and calls our analytics client. We sometimes get more students than seats, and when analytics is slow the request takes forever. Please restructure enrollment properly with tests. Write the files (models, whatever services/domain modules you think we need, the view, tests) into a courses/ folder, don't run anything.
