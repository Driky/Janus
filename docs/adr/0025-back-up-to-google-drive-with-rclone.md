# 0025. Back up database dumps to Google Drive with rclone, not Proton Drive

Date: 2026-12-03 · Status: Accepted

## Context

The database must survive losing the host (#10). Coolify can only push backups to S3-compatible, SFTP, FTPS or WebDAV storage ([docs](https://coolify.io/docs/databases/backups)), so neither Google Drive nor Proton Drive is a native target.

## Decision

Coolify writes scheduled dumps to `/data/coolify/backups/`; a host cron job runs `rclone sync` from there to a Google Drive folder. rclone's Google Drive backend is stable.

Rejected for now: Proton Drive, since rclone's Proton Drive backend has no active maintainer and failing integration tests ([forum](https://forum.rclone.org/t/proton-drive-uploads-failing-with-code-200501-2501-loop-after-re-auth-v1-71-1/53373/2.md)). Proton now ships an official Drive CLI and SDK; revisit once it can run headless on a host.

## Consequences

- An agent runs a weekly restore test: it downloads the newest dump from Google Drive, restores it into a throwaway `postgres:19` container, runs migrations and a smoke query per module schema, and reports pass or fail. A failure, or a dump older than 26 hours, alerts us.
- A restore is more than loading a dump: the bot must read the outbox from the start afterwards, in an ordered procedure (`apps/server/README.md`, Backups and restore).
- Neither the backup nor the restore test is built yet (#10, #16, both open).
