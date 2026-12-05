import { matchesGlob } from "node:path";

import type { Service } from "./services.ts";

// The git operations a plan needs, so the plan can be tested without a
// repository.
export type Git = {
  commitExists(sha: string): Promise<boolean>;
  // True when `ancestor` is `descendant` or one of its ancestors.
  isAncestor(ancestor: string, descendant: string): Promise<boolean>;
  // The files that differ between two commits, without rename detection.
  changedFiles(from: string, to: string): Promise<string[]>;
};

export type PlanEntry = {
  readonly service: Service;
  readonly deploy: boolean;
  readonly reason: string;
};

// Decides whether `service` deploys at `head`, given the commit it was last
// deployed from (`previous`, null when none is recorded).
export async function planService(
  service: Service,
  previous: string | null,
  head: string,
  git: Git,
): Promise<PlanEntry> {
  if (previous === null) {
    return { service, deploy: true, reason: "no previous deploy recorded" };
  }
  if (previous === head) {
    return { service, deploy: false, reason: "already deployed from this commit" };
  }
  const last = shortSha(previous);
  if (!(await git.commitExists(previous))) {
    return {
      service,
      deploy: true,
      reason: `last deployed from ${last}, which is not in this clone's history (main was rewritten)`,
    };
  }
  if (await git.isAncestor(head, previous)) {
    return {
      service,
      deploy: false,
      reason: `last deployed from ${last}, which is newer than this commit; a release never rolls back`,
    };
  }
  if (!(await git.isAncestor(previous, head))) {
    return {
      service,
      deploy: true,
      reason: `last deployed from ${last}, which is not an ancestor of this commit (main was rewritten)`,
    };
  }
  const changed = await git.changedFiles(previous, head);
  const matching = changed.filter((file) =>
    service.watchPaths.some((pattern) => matchesGlob(file, pattern)),
  );
  if (matching.length > 0) {
    return {
      service,
      deploy: true,
      reason: `${matchingSummary(matching)} since ${last} ${matching.length === 1 ? "matches" : "match"} its paths: ${namedFiles(matching)}`,
    };
  }
  return { service, deploy: false, reason: `unchanged since ${last}` };
}

// The first 12 hex characters, enough to name a commit in a log line.
function shortSha(sha: string): string {
  return sha.slice(0, 12);
}

// How many files a reason names; the rest are only counted.
const NAMED_FILES = 3;

function matchingSummary(files: string[]): string {
  return files.length === 1 ? "1 changed file" : `${files.length} changed files`;
}

function namedFiles(files: string[]): string {
  const named = files.slice(0, NAMED_FILES).join(", ");
  const rest = files.length - NAMED_FILES;
  return rest > 0 ? `${named} and ${rest} more` : named;
}
