import { expect, test } from "@playwright/test";

// The built app serves the health check the way Coolify calls it, which a
// unit test of the handler cannot show: a prerendered route, for example,
// would be served as a static file without the no-store header.
test("serves the health check from the production build", async ({ request }) => {
  const expectedStatus = 200;
  const expectedBody = "ok";
  const expectedCacheControl = "no-store";

  const response = await request.get("/health");

  expect({
    status: response.status(),
    body: await response.text(),
    cacheControl: response.headers()["cache-control"],
  }).toEqual({ status: expectedStatus, body: expectedBody, cacheControl: expectedCacheControl });
});
