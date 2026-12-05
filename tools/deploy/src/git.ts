import { execFile } from "node:child_process";
import { promisify } from "node:util";

import type { Git } from "./plan.ts";

const run = promisify(execFile);

// The plan's git operations on the clone in `cwd`. Arguments go to git as a
// list, never through a shell.
export function localGit(cwd: string): Git {
  const git = async (...args: string[]): Promise<string> => {
    const { stdout } = await run("git", args, { cwd, maxBuffer: 64 * 1024 * 1024 });
    return stdout;
  };

  return {
    commitExists: async () => true,
    isAncestor: async () => true,
    // --no-renames: a file moved out of a folder counts for both its old and
    // its new path. -z: paths as they are, without quoting.
    changedFiles: async (from, to) => {
      const output = await git("diff", "--name-only", "--no-renames", "-z", from, to);
      return output.split("\0").filter((path) => path !== "");
    },
  };
}
