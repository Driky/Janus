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

export type Plan = {
  readonly head: string;
  // One entry per service, in stage order.
  readonly entries: readonly PlanEntry[];
  // The services to deploy, grouped by stage, lowest stage first.
  readonly stages: readonly Stage[];
};

export type Stage = {
  readonly number: number;
  readonly services: readonly Service[];
};

// Plans every service at `head`. `previousOf` gives the commit a service was
// last deployed from: its record for a release, one base commit for a dry
// run.
export async function buildPlan(
  services: readonly Service[],
  head: string,
  previousOf: (service: Service) => string | null,
  git: Git,
): Promise<Plan> {
  const ordered = [...services].sort((first, second) => first.stage - second.stage);
  const entries = await Promise.all(
    ordered.map((service) => planService(service, previousOf(service), head, git)),
  );
  const stages = new Map<number, Service[]>();
  for (const entry of entries.filter((candidate) => candidate.deploy)) {
    const stage = stages.get(entry.service.stage) ?? [];
    stage.push(entry.service);
    stages.set(entry.service.stage, stage);
  }
  const grouped = [...stages].map(([number, members]) => ({ number, services: members }));
  return { head, entries, stages: grouped };
}

// The plan as log lines: each service's decision and why, then the stages.
export function formatPlan(plan: Plan): string {
  const head = shortSha(plan.head);
  const width = Math.max(...plan.entries.map((entry) => entry.service.name.length));
  const decisions = plan.entries.map((entry) => {
    const name = entry.service.name.padEnd(width);
    const action = actionOf(entry).padEnd("deploy".length);
    const reason = oneLine(entry.reason);
    return `  ${name}  ${action}  ${reason}`;
  });
  const stages = plan.stages.map((stage) => {
    const names = stage.services.map((service) => service.name).join(", ");
    return `Stage ${stage.number}: ${names}`;
  });
  const outcome = stages.length > 0 ? stages : ["Nothing to deploy."];
  return [`Deploy plan for ${head}:`, ...decisions, ...outcome].join("\n");
}

// The plan as a Markdown table, for the job summary ($GITHUB_STEP_SUMMARY).
export function planMarkdown(plan: Plan): string {
  const head = shortSha(plan.head);
  const rows = plan.entries.map((entry) => {
    const action = actionOf(entry);
    const reason = tableCell(entry.reason);
    return `| ${entry.service.name} | ${entry.service.stage} | ${action} | ${reason} |`;
  });
  return [
    `### Deploy plan for \`${head}\``,
    "",
    "| Service | Stage | Action | Reason |",
    "| --- | --- | --- | --- |",
    ...rows,
    "",
  ].join("\n");
}

// Text that stays on one log line: a reason names changed files, and a line
// break in a file name would start a line of its own, which GitHub Actions
// reads as a workflow command when it starts with `::`. A break shows as
// `\n` or `\r`, as git quotes it.
function oneLine(text: string): string {
  return text.replaceAll("\n", "\\n").replaceAll("\r", "\\r");
}

// Text that stays in one Markdown table cell: a reason names changed files,
// and a file name may hold a pipe, which would end the cell, or a line
// break, which would end the row; the break shows as `\n`, as git quotes it.
function tableCell(text: string): string {
  return text.replaceAll("|", "\\|").replaceAll("\n", "\\n");
}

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
  const patterns = service.watchPaths.map(hideLeadingDots);
  const matching = changed.filter((file) =>
    patterns.some((pattern) => matchesGlob(hideLeadingDots(file), pattern)),
  );
  if (matching.length > 0) {
    return { service, deploy: true, reason: matchingReason(matching, last) };
  }
  return { service, deploy: false, reason: `unchanged since ${last}` };
}

function actionOf(entry: PlanEntry): string {
  return entry.deploy ? "deploy" : "skip";
}

// The first 12 hex characters, enough to name a commit in a log line.
export function shortSha(sha: string): string {
  return sha.slice(0, 12);
}

// matchesGlob never lets `*` or `**` match a name that starts with a dot,
// and has no option to allow it, while a dotfile can be a build input
// (apps/server/.dockerignore decides what goes into the server's image).
// Swapping the leading dot of every path segment, in the file and the
// pattern alike, for a character no repository path holds (one from
// Unicode's private use area) lifts that rule and keeps literal dots in
// patterns working.
const HIDDEN_DOT = "\uE000";

function hideLeadingDots(path: string): string {
  return path
    .split("/")
    .map((segment) => (segment.startsWith(".") ? HIDDEN_DOT + segment.slice(1) : segment))
    .join("/");
}

// How many files a reason names; the rest are only counted.
const NAMED_FILES = 3;

// "2 changed files since <commit> match its paths: <first files> and N more"
function matchingReason(files: string[], since: string): string {
  const count = files.length === 1 ? "1 changed file" : `${files.length} changed files`;
  const verb = files.length === 1 ? "matches" : "match";
  const named = files.slice(0, NAMED_FILES).join(", ");
  const rest = files.length - NAMED_FILES;
  const list = rest > 0 ? `${named} and ${rest} more` : named;
  return `${count} since ${since} ${verb} its paths: ${list}`;
}
