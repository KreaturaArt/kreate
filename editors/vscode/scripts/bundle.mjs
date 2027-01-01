// Bundles the extension into out/, for the desktop and for the browser, with the licences of
// everything in it (out/THIRD_PARTY.md), a README that names kreate's commit (out/README.md), and the
// repository's changelog, which is of every part (out/CHANGELOG.md).

import { execFileSync } from "node:child_process";
import { copyFileSync, readdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { build } from "esbuild";

const extension = fileURLToPath(new URL("..", import.meta.url));
const shared = {
  absWorkingDir: extension,
  bundle: true,
  external: ["vscode"],
  format: "cjs",
  logLevel: "info",
  metafile: true,
  minify: true,
  outdir: "out",
  sourcemap: true,
};
const bundles = await Promise.all([
  build({ ...shared, entryPoints: ["src/desktop.ts"], platform: "node", target: "node20" }),
  build({ ...shared, entryPoints: ["src/browser.ts"], platform: "browser", target: "es2022" }),
]);

/** The folders of the packages that a bundle has files of. */
const packages = new Set();
for (const { metafile } of bundles) {
  for (const input of Object.keys(metafile.inputs)) {
    const found = input.match(/^(?:.*\/)?node_modules\/(?:@[^/]+\/)?[^/]+/);
    if (found) packages.add(found[0]);
  }
}
const sections = [...packages].sort().map((folder) => {
  const { name, version } = JSON.parse(readFileSync(join(extension, folder, "package.json")));
  const file = readdirSync(join(extension, folder)).find((entry) => /^licen[cs]e/i.test(entry));
  if (!file) throw new Error(`${name} has no licence file`);
  return section(`${name} ${version}`, readFileSync(join(extension, folder, file), "utf8"));
});
// What the server has in it: Zig's standard library and two packages of kreate's.
for (const file of readdirSync(join(extension, "licenses"))) {
  const text = readFileSync(join(extension, "licenses", file), "utf8");
  sections.push(section(file.replace(/\.txt$/, ""), text));
}
writeFileSync(
  join(extension, "out", "THIRD_PARTY.md"),
  `# What this extension has in it, and its licences\n\n${sections.join("\n")}`,
);
copyFileSync(join(extension, "../../CHANGELOG.md"), join(extension, "out", "CHANGELOG.md"));

const git = (...parameters) =>
  execFileSync("git", parameters, { cwd: extension, encoding: "utf8" }).trim();
const commit = git("rev-parse", "HEAD");
const changed = git("status", "--porcelain", "--", ".", "../../kreate") !== "";
writeFileSync(
  join(extension, "out", "README.md"),
  `${readFileSync(join(extension, "README.md"), "utf8").trimEnd()}

The server in this package is kreate's at commit
[\`${commit.slice(0, 7)}\`](https://github.com/KreaturaArt/kreate/tree/${commit})${
    changed ? ", with changes that aren't committed" : ""
  }.
`,
);

function section(title, text) {
  return `## ${title}\n\n\`\`\`text\n${text.trim()}\n\`\`\`\n`;
}
