import { execFile } from "node:child_process";
import { promisify } from "node:util";

import type { Git } from "./plan.ts";

const run = promisify(execFile);

// The commit HEAD points at in the clone in `cwd`.
export async function headSha(cwd: string): Promise<string> {
  const { stdout } = await run("git", ["rev-parse", "--verify", "HEAD"], { cwd });
  return stdout.trim();
}

// The plan's git operations on the clone in `cwd`. Arguments go to git as a
// list, never through a shell.
export function localGit(cwd: string): Git {
  const git = async (...args: string[]): Promise<string> => {
    const { stdout } = await run("git", args, { cwd, maxBuffer: 64 * 1024 * 1024 });
    return stdout;
  };

  return {
    // A shallow or rewritten history may lack the commit. rev-parse exits
    // with 1 when no such commit is in the clone, as it does for a malformed
    // ID; any other failure (git cannot start, the folder is no repository)
    // is an error, which would otherwise read as a rewritten main.
    commitExists: async (sha) => {
      try {
        await git("rev-parse", "--verify", "--quiet", `${sha}^{commit}`);
        return true;
      } catch (error) {
        if (exitCode(error) === 1) {
          return false;
        }
        throw error;
      }
    },
    // Exit status 1 means "not an ancestor"; any other failure is an error.
    isAncestor: async (ancestor, descendant) => {
      try {
        await git("merge-base", "--is-ancestor", ancestor, descendant);
        return true;
      } catch (error) {
        if (exitCode(error) === 1) {
          return false;
        }
        throw error;
      }
    },
    // --no-renames: a file moved out of a folder counts for both its old and
    // its new path. -z: paths as they are, without quoting.
    changedFiles: async (from, to) => {
      const output = await git("diff", "--name-only", "--no-renames", "-z", from, to);
      return output.split("\0").filter((path) => path !== "");
    },
  };
}

function exitCode(error: unknown): unknown {
  return error instanceof Error && "code" in error ? error.code : undefined;
}
