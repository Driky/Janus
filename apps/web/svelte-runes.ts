/**
 * Chooses the Svelte compiler's runes mode for a file: on for our own
 * components, and left to the library (`undefined`) for any file inside
 * `node_modules`, whichever path separator the platform uses.
 */
export function runesModeFor({ filename }: { filename: string }): true | undefined {
  return filename.split(/[/\\]/).includes("node_modules") ? undefined : true;
}
