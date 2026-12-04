import { render } from "svelte/server";
import { describe, expect, it } from "vite-plus/test";

import HomePage from "./+page.svelte";

describe("home page", () => {
  it("shows the app name as the page heading", () => {
    const expectedHeading = "<h1>Janus</h1>";

    const { body } = render(HomePage);

    expect(body).toContain(expectedHeading);
  });
});
