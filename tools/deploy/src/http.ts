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
  const response = await fetchFn(url, init);
  if (!response.ok) {
    const body = await response.text();
    throw new HttpError(`${request} answered ${response.status}: ${body}`, response.status);
  }
  return response.json();
}
