import fc from "fast-check";
import { describe, expect, it } from "vite-plus/test";

import { runesModeFor } from "./svelte-runes";

const separator = fc.constantFrom("/", "\\");

// Folder and file names: arbitrary strings without a separator, plus names
// that only resemble node_modules.
const name = fc.oneof(
  fc.string({ minLength: 1 }).filter((text) => !/[/\\]/.test(text) && text !== "node_modules"),
  fc.constantFrom("node_module", "node_modules.bak", "my-node_modules", "Node_Modules"),
);

// A path of the given names, each preceded by either separator, so one path
// can mix POSIX and Windows separators.
function pathOf(names: fc.Arbitrary<string[]>): fc.Arbitrary<string> {
  return names.chain((parts) =>
    fc
      .array(separator, { minLength: parts.length, maxLength: parts.length })
      .map((separators) => parts.map((part, index) => separators[index] + part).join("")),
  );
}

describe("runes mode", () => {
  it("is on for any file outside node_modules", () => {
    const runesOn = true;
    const ownFile = pathOf(fc.array(name, { minLength: 1 }));

    fc.assert(
      fc.property(ownFile, (filename) => {
        expect(runesModeFor({ filename })).toBe(runesOn);
      }),
    );
  });

  it("is left to the library for any file inside node_modules", () => {
    const librarySetting = undefined;
    const libraryFile = fc
      .tuple(
        pathOf(fc.array(name)),
        pathOf(fc.constant(["node_modules"])),
        pathOf(fc.array(name, { minLength: 1 })),
      )
      .map((parts) => parts.join(""));

    fc.assert(
      fc.property(libraryFile, (filename) => {
        expect(runesModeFor({ filename })).toBe(librarySetting);
      }),
    );
  });
});
