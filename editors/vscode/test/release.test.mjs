import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { releaseProblem } from "../scripts/release.mjs";

const changelog = "# Changelog\n\n## 0.2.0 (2027-02-03)\n\n- New.\n\n## 0.1.0 (not released yet)\n";

test("a tag releases the version of package.json that the changelog has with its day", () => {
  assert.equal(releaseProblem("vscode/v0.2.0", "0.2.0", changelog), null);
});

test("a tag of another version, or in another form, releases nothing", () => {
  for (const tag of ["vscode/v0.1.0", "vscode/v0.2.0-1", "vscode-v0.2.0", "v0.2.0", ""]) {
    assert.match(releaseProblem(tag, "0.2.0", changelog), /package\.json has version 0\.2\.0/);
  }
});

test("a version without its entry in the changelog, or without a day, isn't released", () => {
  assert.match(releaseProblem("vscode/v0.3.0", "0.3.0", changelog), /has no '## 0\.3\.0 /);
  assert.match(releaseProblem("vscode/v0.1.0", "0.1.0", changelog), /without the day/);
  // Not the entry of a version that only starts the same.
  assert.match(releaseProblem("vscode/v0.2", "0.2", changelog), /has no '## 0\.2 /);
});

test("the changelog has an entry for the version of package.json", () => {
  const read = (name) => readFileSync(new URL(`../${name}`, import.meta.url), "utf8");
  const { version } = JSON.parse(read("package.json"));
  assert.ok(read("CHANGELOG.md").includes(`\n## ${version} (`));
});
