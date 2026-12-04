import { render } from "svelte/server";
import { describe, expect, it } from "vite-plus/test";

import HomePage from "./+page.svelte";
import type { PageProps } from "./$types";

function renderHomePage(serverStatus: PageProps["data"]["serverStatus"]): string {
  const props: PageProps = { params: {}, data: { serverStatus }, form: undefined };
  return render(HomePage, { props }).body;
}

describe("home page", () => {
  it("shows the app name as the page heading", () => {
    const expectedHeading = "<h1>Janus</h1>";

    const body = renderHomePage({ state: "up", message: "pong" });

    expect(body).toContain(expectedHeading);
  });

  it("shows the server's answer to a ping when it is up", () => {
    const message = "pong";
    const expectedStatus = "Up: the server answered <q>pong</q> to a ping.";

    const body = renderHomePage({ state: "up", message });

    expect(body).toContain(expectedStatus);
  });

  it("shows that the server is down when the ping failed", () => {
    const expectedStatus = "Down: the ping to the server failed.";

    const body = renderHomePage({ state: "down" });

    expect(body).toContain(expectedStatus);
  });
});
