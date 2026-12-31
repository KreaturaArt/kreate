// Says whether a tag may release this folder as it is, and what its version is:
//
//     node scripts/release.mjs vscode/v0.1.0
//
// Without a tag it checks what a tag for the version of package.json would need, and only warns.

import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

/** Why `tag` can't release `version` with this changelog, or null if it can. */
export function releaseProblem(tag, version, changelog) {
  const expected = `vscode/v${version}`;
  if (tag !== expected) {
    return `the tag is '${tag}', but package.json has version ${version}, whose tag is '${expected}'`;
  }
  const heading = changelog.split("\n").find((line) => line.startsWith(`## ${version} `));
  if (!heading) return `CHANGELOG.md has no '## ${version} (YYYY-MM-DD)'`;
  if (!/^## \S+ \(\d{4}-\d{2}-\d{2}\)$/.test(heading)) {
    return `CHANGELOG.md has '${heading}', without the day of the release as (YYYY-MM-DD)`;
  }
  return null;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const read = (name) => readFileSync(new URL(`../${name}`, import.meta.url), "utf8");
  const { version } = JSON.parse(read("package.json"));
  const tag = process.argv[2];
  const problem = releaseProblem(tag ?? `vscode/v${version}`, version, read("CHANGELOG.md"));
  if (!problem) {
    console.log(`${version} can be released`);
  } else if (tag !== undefined) {
    console.error(`error: ${problem}`);
    process.exitCode = 1;
  } else {
    console.log(`${version} can't be released yet: ${problem}`);
  }
}
