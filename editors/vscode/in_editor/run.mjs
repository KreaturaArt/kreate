// Installs kreate.vsix in a VS Code of its own and drives it there (suite.cjs), once for each
// way to open a story. `VSCODE_VERSION` chooses another version than the newest one, and
// `KREATE` names a `kreate` command to try as the server too.

import { spawnSync } from "node:child_process";
import {
  cpSync,
  createWriteStream,
  existsSync,
  globSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  realpathSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import {
  downloadAndUnzipVSCode,
  resolveCliArgsFromVSCodeExecutablePath,
  runTests,
} from "@vscode/test-electron";

const here = fileURLToPath(new URL(".", import.meta.url));
const extension = join(here, "..");
const samples = join(extension, "..", "..", "samples");
const vsix = join(extension, "kreate.vsix");
if (!existsSync(vsix)) throw new Error("build kreate.vsix first: mise run package");

// VS Code gives files their real path. Its sockets are in there too, whose paths may only be
// short, which the usual folder of macOS isn't.
const temporary = process.platform === "darwin" ? "/tmp" : tmpdir();
const root = realpathSync.native(mkdtempSync(join(temporary, "kreate-")));
const vscodeExecutablePath = await downloadAndUnzipVSCode({
  cachePath: join(extension, ".vscode-test"),
  version: process.env.VSCODE_VERSION || "stable",
});
let failures = 0;
const installed = ["--extensions-dir", join(root, "extensions")];
install();

/** A copy of a sample's folder at `path`, which the tests may change. */
function copy(sample, ...path) {
  const folder = join(root, ...path);
  cpSync(join(samples, sample), folder, { recursive: true });
  return folder;
}

const story = copy("stair", "one", "Schöne Grüße");
await run("story", story);

const first = copy("stair", "two", "story");
const second = copy("cabin", "three", "story");
const workspace = join(root, "both.code-workspace");
writeFileSync(workspace, JSON.stringify({ folders: [{ path: first }, { path: second }] }));
await run("folders", workspace);

const alone = join(root, "alone");
mkdirSync(alone);
writeFileSync(join(alone, "alone.krt"), "area booth\ncue hello\n| Hi.\nend cue\n");
await run("file", join(alone, "alone.krt"));

if (process.env.KREATE) {
  const settings = { "kreate.server.path": process.env.KREATE };
  await run("native", copy("stair", "four", "story"), settings);
}

process.exit(failures === 0 ? 0 : 1);

function install() {
  const [cli, ...options] = resolveCliArgsFromVSCodeExecutablePath(vscodeExecutablePath);
  // The last of an option counts, and these come with folders of their own.
  const args = [...options, ...installed, "--user-data-dir", join(root, "install")];
  args.push("--install-extension", vsix);
  // There it is a batch file, which only a shell runs.
  const shell = process.platform === "win32";
  const words = [cli, ...args].map((word) => shell ? `"${word}"` : word);
  const { status } = spawnSync(words[0], words.slice(1), { stdio: "inherit", shell });
  if (status !== 0) throw new Error(`kreate.vsix isn't installed: ${status}`);
}

/** Opens `place` and runs the tests called `name`. */
async function run(name, place, settings = {}) {
  console.log(`\n# ${name}`);
  const user = join(root, `user-${name}`);
  mkdirSync(join(user, "User"), { recursive: true });
  writeFileSync(join(user, "User", "settings.json"), JSON.stringify(settings));
  const screenless = process.platform === "linux" ? ["--ozone-platform=headless"] : [];
  // VS Code says a lot there that isn't ours.
  const log = join(root, `${name}.log`);
  const output = createWriteStream(log);
  const report = join(root, `${name}.txt`);
  let isGood = true;
  try {
    await runTests({
      vscodeExecutablePath,
      extensionDevelopmentPath: here,
      extensionTestsPath: join(here, "suite.cjs"),
      extensionTestsEnv: { KREATE_TESTS: name, KREATE_REPORT: report },
      launchArgs: [place, ...installed, "--user-data-dir", user, ...screenless],
      stdout: output,
      stderr: output,
    });
  } catch (failure) {
    isGood = false;
    failures++;
    console.log(`${failure}; VS Code's own output is in ${log}`);
  }
  if (existsSync(report)) console.log(readFileSync(report, "utf8"));
  if (isGood) return;
  for (const path of globSync("logs/**/KreaturaArt.kreate/kreate.log", { cwd: user })) {
    console.log(`What the extension logged:\n${readFileSync(join(user, path), "utf8")}`);
  }
}
