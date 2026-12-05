import { HttpError } from "./http.ts";
import type { Log } from "./log.ts";

// How long a read outside the polls (main's tip on GitHub before a stage, a
// service's Coolify application before its deploy) keeps retrying a
// transient error before it fails. A proxy's 502 or a restarting API passes
// within seconds; an outage that lasts longer is not one a retry fixes.
export const TRANSIENT_RETRY_BUDGET_MS = 60_000;

// A request that got no answer (a network error, or none within the request
// timeout) or a server error (5xx) is worth another try; any other error is
// final.
export function isTransient(error: unknown): boolean {
  return error instanceof HttpError && (error.status === null || error.status >= 500);
}

export type RetryOptions = {
  readonly log: Log;
  readonly now: () => number;
  readonly sleep: (ms: number) => Promise<void>;
  // The wait between two tries.
  readonly intervalMs: number;
};

// Runs `read`, and runs it again after a transient error, with a warning
// naming `what`, until it succeeds or TRANSIENT_RETRY_BUDGET_MS passed since
// the first try; its error is thrown then, and any other error at once.
// Only for reads: a request that starts something, such as a deploy, is
// never repeated.
export async function readRetrying<T>(
  read: () => Promise<T>,
  what: string,
  options: RetryOptions,
): Promise<T> {
  const started = options.now();
  for (;;) {
    try {
      return await read();
    } catch (error) {
      if (!isTransient(error) || options.now() - started >= TRANSIENT_RETRY_BUDGET_MS) {
        throw error;
      }
      const message = error instanceof Error ? error.message : String(error);
      options.log.warning(`${what} failed, retrying: ${message}`);
      await options.sleep(options.intervalMs);
    }
  }
}
