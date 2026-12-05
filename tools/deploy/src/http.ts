// One JSON request to an HTTP API, shared by the Coolify and GitHub clients.
export async function requestJson(
  fetchFn: typeof fetch,
  url: string,
  init: RequestInit,
): Promise<unknown> {
  const response = await fetchFn(url, init);
  return response.json();
}
