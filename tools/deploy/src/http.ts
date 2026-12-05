// A failed request. `status` is the HTTP status the API answered with, or
// null when no answer came (a network error), so callers can tell a
// transient failure from a final one.
export class HttpError extends Error {
  readonly status: number | null;

  constructor(message: string, status: number | null) {
    super(message);
    this.name = "HttpError";
    this.status = status;
  }
}

// How long one request may take before it counts as unanswered, unless the
// client is given another limit.
export const REQUEST_TIMEOUT_MS = 30_000;

// The User-Agent of every request, to Coolify and GitHub alike. GitHub's
// API refuses a request without one, and Cloudflare in front of Coolify
// refuses some clients' own agents (error 1010).
export const USER_AGENT = "janus-deploy";

// One JSON request to an HTTP API, shared by the Coolify and GitHub clients.
// Error messages name the method and URL, never the headers, which carry
// the token. A request that gets no answer within `timeoutMs` is aborted
// and fails like a network error.
export async function requestJson(
  fetchFn: typeof fetch,
  url: string,
  init: RequestInit,
  timeoutMs: number = REQUEST_TIMEOUT_MS,
): Promise<unknown> {
  const request = `${init.method ?? "GET"} ${url}`;
  let response: Response;
  let body: string;
  try {
    response = await fetchFn(url, {
      ...init,
      headers: withUserAgent(init.headers),
      signal: AbortSignal.timeout(timeoutMs),
    });
    body = await response.text();
  } catch (error) {
    throw new HttpError(`${request} failed: ${messageOf(error)}`, null);
  }
  if (!response.ok) {
    throw new HttpError(`${request} answered ${response.status}: ${body}`, response.status);
  }
  try {
    return JSON.parse(body);
  } catch {
    throw new HttpError(
      `${request} answered ${response.status} with invalid JSON: ${body}`,
      response.status,
    );
  }
}

function withUserAgent(headers: HeadersInit | undefined): Headers {
  const all = new Headers(headers);
  all.set("user-agent", USER_AGENT);
  return all;
}

// The error's message, followed by its cause's, where Node's fetch keeps the
// reason ("fetch failed (connect ECONNREFUSED ...)").
function messageOf(error: unknown): string {
  if (!(error instanceof Error)) {
    return String(error);
  }
  const cause = error.cause instanceof Error ? ` (${error.cause.message})` : "";
  return `${error.message}${cause}`;
}
