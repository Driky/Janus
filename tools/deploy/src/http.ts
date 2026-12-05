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

// One JSON request to an HTTP API, shared by the Coolify and GitHub clients.
// Error messages name the method and URL, never the headers, which carry
// the token.
export async function requestJson(
  fetchFn: typeof fetch,
  url: string,
  init: RequestInit,
): Promise<unknown> {
  const request = `${init.method ?? "GET"} ${url}`;
  let response: Response;
  let body: string;
  try {
    response = await fetchFn(url, init);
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

// The error's message, followed by its cause's, where Node's fetch keeps the
// reason ("fetch failed (connect ECONNREFUSED ...)").
function messageOf(error: unknown): string {
  if (!(error instanceof Error)) {
    return String(error);
  }
  const cause = error.cause instanceof Error ? ` (${error.cause.message})` : "";
  return `${error.message}${cause}`;
}
