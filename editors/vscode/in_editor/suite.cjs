// The extension in VS Code, driven through VS Code's own commands. run.mjs says which tests.

const assert = require("node:assert/strict");
const { appendFileSync, readFileSync, writeFileSync } = require("node:fs");
const { basename } = require("node:path");
const vscode = require("vscode");

const { commands, languages, window, workspace, Range, WorkspaceEdit } = vscode;
const millisecondsMax = 20_000;
const testMillisecondsMax = 120_000;
const pause = (milliseconds) => new Promise((resolve) => setTimeout(resolve, milliseconds));
const report = (line) => appendFileSync(process.env.KREATE_REPORT, `${line}\n`);
let api;

/** What `promise` gives, or an error when it takes too long: VS Code may never answer. */
async function within(milliseconds, what, promise) {
  let timer;
  const late = new Promise((_, reject) => {
    timer = setTimeout(() => reject(new Error(`never came: ${what}`)), milliseconds);
  });
  try {
    return await Promise.race([promise, late]);
  } finally {
    clearTimeout(timer);
  }
}

/** Waits until `look` gives something other than false or nothing. */
async function until(what, look) {
  const end = Date.now() + millisecondsMax;
  while (Date.now() < end) {
    const found = await within(end - Date.now(), what, look());
    if (found) return found;
    await pause(20);
  }
  throw new Error(`never came: ${what}`);
}

async function open(glob) {
  const [uri] = await workspace.findFiles(glob);
  assert.ok(uri, `${glob} isn't in the folders`);
  const document = await workspace.openTextDocument(uri);
  await window.showTextDocument(document);
  return document;
}

/** The place `offset` characters into the first `text`. */
function placeOf(document, text, offset = 0) {
  const start = document.getText().indexOf(text);
  assert.ok(start >= 0, `${text} isn't in ${document.uri.path}`);
  return document.positionAt(start + offset);
}

/** Puts `text` in place of the first `old`. */
async function change(document, old, text) {
  const edit = new WorkspaceEdit();
  const start = placeOf(document, old);
  edit.replace(document.uri, new Range(start, placeOf(document, old, old.length)), text);
  assert.ok(await workspace.applyEdit(edit));
}

/**
 * Puts `text` in place of the first `old` and saves, which has VS Code lay it out as before. It
 * does so only once it has started altogether, which may be seconds after the tests have begun.
 */
async function formatsOnSave(document, old, text) {
  const before = document.getText();
  await until("the layout", async () => {
    await change(document, old, text);
    assert.ok(await document.save());
    if (document.getText() === before) return true;
    await change(document, text, old);
    return false;
  });
}

const messagesOf = ({ uri }) => languages.getDiagnostics(uri).map(({ message }) => message);
const says = (document, text) => () => messagesOf(document).some((each) => each.includes(text));
const saysNot = (document, text) => () => !says(document, text)();
const linked = (document) => until("what the story says", says(document, "the host binds"));
const ask = (command, { uri }, ...rest) => commands.executeCommand(command, uri, ...rest);

/** What may be done at `range`; nothing when the text changes meanwhile, which has VS Code stop. */
async function actionsOf(document, range) {
  try {
    return await ask("vscode.executeCodeActionProvider", document, range);
  } catch (failure) {
    if (failure.name === "Canceled") return [];
    throw failure;
  }
}

/** Where the declaration of what is at `place` is, as `file:line`. */
async function definitionOf(document, place) {
  const [found] = await ask("vscode.executeDefinitionProvider", document, place);
  assert.ok(found, "no definition");
  const uri = found.targetUri ?? found.uri;
  const range = found.targetSelectionRange ?? found.range;
  assert.ok(workspace.getWorkspaceFolder(uri), `${uri} is in none of the folders`);
  return `${basename(uri.path)}:${range.start.line + 1}`;
}

const storyTests = {
  "the story is linked when a file of it opens": async () => {
    const document = await open("story.krt");
    assert.equal(document.languageId, "kreate");
    await linked(document);
  },
  "the story is linked again after a change that nothing asks about": async () => {
    // One in an editor would have VS Code ask for fixes, for which the story is linked at once.
    const [uri] = await workspace.findFiles("depths/depths.krt");
    const document = await workspace.openTextDocument(uri);
    await change(document, "choose_card(.", "choose_cart(.");
    const start = Date.now();
    await until("the error", says(document, "choose_cart"));
    report(`     after ${Date.now() - start} ms`);
    await change(document, "choose_cart(.", "choose_card(.");
    await until("no error", saysNot(document, "choose_cart"));
  },
  "a quick fix corrects it": async () => {
    const document = await open("story.krt");
    await change(document, "flight = 1\n        if", "deepest_lost = 1\n        if");
    const place = placeOf(document, "deepest_lost", 2);
    const fix = await until("the fix", async () => {
      const actions = await actionsOf(document, new Range(place, place));
      return actions.find(({ edit, title }) => edit && title.includes("deepest_last"));
    });
    assert.ok(await workspace.applyEdit(fix.edit));
    await until("no error", saysNot(document, "deepest_lost"));
    await change(document, "deepest_last = 1\n        if", "flight = 1\n        if");
  },
  "a note's place is shown": async () => {
    const document = await open("story.krt");
    // An event that nothing answers: the place is the line that answers another one.
    await change(document, "\non happen(.attempt_ended)", "\n// on happen(.attempt_ended)");
    const found = await until("a place", async () => {
      for (const [uri, notes] of languages.getDiagnostics()) {
        await workspace.openTextDocument(uri);
        for (const { range } of notes) {
          const actions = await actionsOf({ uri }, range);
          const shows = actions.find(({ command }) => command?.command === "kreate.show");
          if (shows) return shows;
        }
      }
    });
    const { command, arguments: places } = found.command;
    await window.showTextDocument((await workspace.findFiles("relics.ziggy"))[0]);
    await commands.executeCommand(command, ...places);
    await until("the place", () => {
      // Between two editors, none is active.
      const editor = window.activeTextEditor;
      const line = editor?.selection.start.line;
      return editor?.document === document && line === places[0].range.start.line;
    });
    await change(document, "\n// on happen(.attempt_ended)", "\non happen(.attempt_ended)");
    await linked(document);
  },
  "completion knows the story's names": async () => {
    const document = await open("depths/depths.krt");
    const place = placeOf(document, "go hidden_door", 3);
    const { items } = await ask("vscode.executeCompletionItemProvider", document, place);
    const labels = items.map(({ label }) => label.label ?? label);
    assert.ok(labels.includes("bell_room"), `${labels}`);
  },
  "hover says what a name is": async () => {
    const document = await open("story.krt");
    const place = placeOf(document, "extern routine fight", 16);
    const [hover] = await ask("vscode.executeHoverProvider", document, place);
    assert.ok(hover, "no hover");
    const text = hover.contents.map((each) => each.value ?? each).join("\n");
    assert.match(text, /The game plays the fight/);
  },
  "a definition may be in another file, script or data": async () => {
    const document = await open("depths/depths.krt");
    const inScript = await definitionOf(document, placeOf(document, "choose_card(", 2));
    assert.equal(inScript, "story.krt:73");
    const inData = await definitionOf(document, placeOf(document, "relics.drowned_bell", 9));
    assert.match(inData, /^relics\.ziggy:/);
  },
  "every place that names it is found": async () => {
    const document = await open("story.krt");
    const place = placeOf(document, "choose_card(purpose", 2);
    const found = await ask("vscode.executeReferenceProvider", document, place);
    const files = new Set(found.map(({ uri }) => basename(uri.path)));
    assert.ok(files.has("depths.krt") && files.has("story.krt"), `${[...files]}`);
  },
  "a rename changes every file": async () => {
    const document = await open("story.krt");
    const place = placeOf(document, "lose_hp(amount", 2);
    const edit = await ask("vscode.executeDocumentRenameProvider", document, place, "lose_health");
    assert.ok(edit.size >= 2, `${edit.size} files`);
    assert.ok(await workspace.applyEdit(edit));
    const other = await open("depths/depths.krt");
    assert.match(other.getText(), /lose_health\(3\)/);
    await until("no error", () => {
      return saysNot(document, "lose_h")() || says(document, "extern routine lose_health")();
    });
    assert.ok(saysNot(other, "lose_h")());
    for (const each of workspace.textDocuments) if (each.isDirty) assert.ok(await each.save());
  },
  "a file is formatted when it is saved": async () => {
    const document = await open("story.krt");
    await formatsOnSave(document, "    cue greets\n        @reset", "  cue   greets\n   @reset");
  },
  "a data file is checked and formatted by its schema": async () => {
    const document = await open("relics.ziggy");
    assert.equal(document.languageId, "ziggy");
    // The sample may end in a line more than the formatter leaves.
    await commands.executeCommand("editor.action.formatDocument");
    await change(document, ".rarity = .common", ".rarity = .comon");
    await until("the error", () => messagesOf(document).length > 0);
    await change(document, ".rarity = .comon", ".rarity = .common");
    await until("no error", () => messagesOf(document).length === 0);
    await formatsOnSave(document, ".rarity = .common", ".rarity =   .common");
  },
  "a file that something else changes on the disk is read again": async () => {
    const document = await open("story.krt");
    const [other] = await workspace.findFiles("shallows/shallows.krt");
    const before = readFileSync(other.fsPath, "utf8");
    writeFileSync(other.fsPath, before.replace("area wager_pit", "area wager_hole"));
    const errors = () => languages.getDiagnostics().flatMap(([, each]) => each)
      .some(({ severity }) => severity === vscode.DiagnosticSeverity.Error);
    await until("an error for the name that is gone", errors);
    writeFileSync(other.fsPath, before);
    await until("no error", () => !errors());
    assert.ok(document);
  },
  "a server that ends comes back": async () => {
    const document = await open("story.krt");
    const client = api.client();
    const states = [];
    const listener = client.onDidChangeState(({ newState }) => states.push(newState));
    await client.sendNotification({ method: "exit", numberOfParams: 0 });
    // It is started again, and runs.
    await until("another server", () => states.at(-1) === 2);
    listener.dispose();
    await linked(document);
    assert.equal(api.client(), client);
  },
  "the command restarts it": async () => {
    const document = await open("story.krt");
    const client = api.client();
    await commands.executeCommand("kreate.restartServer");
    assert.notEqual(api.client(), client);
    await linked(document);
  },
};

const tests = {
  story: storyTests,
  native: storyTests,
  folders: {
    "each folder has its story": async () => {
      // Windows has a path in more than one case, so VS Code says which folder a file is in.
      const isIn = (uri, index) => workspace.getWorkspaceFolder(uri)?.index === index;
      const [stair, cabin] = [0, 1];
      const document = await open("**/depths.krt");
      assert.ok(isIn(document.uri, stair));
      const place = placeOf(document, "choose_card(", 2);
      assert.equal(await definitionOf(document, place), "story.krt:73");
      const [found] = await ask("vscode.executeDefinitionProvider", document, place);
      assert.ok(isIn(found.targetUri ?? found.uri, stair));
      const others = (await workspace.findFiles("**/*.krt"))
        .filter((uri) => isIn(uri, cabin));
      assert.ok(others.length > 0);
      const other = await workspace.openTextDocument(others[0]);
      const symbols = await ask("vscode.executeDocumentSymbolProvider", other);
      assert.ok(symbols.length > 0);
    },
    "a folder that goes takes its server along": async () => {
      const client = api.client();
      workspace.updateWorkspaceFolders(1, 1);
      await until("another server", () => api.client() && api.client() !== client);
      const document = await open("**/story.krt");
      await linked(document);
    },
  },
  file: {
    "a file without a folder has its syntax errors and is formatted": async () => {
      const document = await until("the file", () => window.activeTextEditor?.document);
      assert.equal(document.languageId, "kreate");
      await until("the error", () => messagesOf(document).length > 0);
      report(`    ${messagesOf(document)}`);
      await change(document, "cue hello", "cue hello again");
      await change(document, "end cue\n", "end cue\nend area\n");
      await until("no error", () => messagesOf(document).length === 0);
      // Until VS Code has started altogether, it saves without formatting.
      await until("the layout", async () => {
        await change(document, "| Hi", "| Hi hi");
        assert.ok(await document.save());
        return /^ {4}cue hello again\n {8}\| Hi /m.test(document.getText());
      });
    },
  },
};

exports.run = async () => {
  const bytes = process.memoryUsage().rss;
  api = await vscode.extensions.getExtension("KreaturaArt.kreate").activate();
  let failures = 0;
  for (const [name, test] of Object.entries(tests[process.env.KREATE_TESTS])) {
    try {
      await within(testMillisecondsMax, "its end", test());
      report(`ok   ${name}`);
    } catch (failure) {
      failures++;
      report(`FAIL ${name}\n${failure.stack}`);
      for (const { uri } of workspace.workspaceFolders ?? []) report(`     folder ${uri.path}`);
      for (const { uri } of workspace.textDocuments) report(`     document ${uri.path}`);
      for (const [uri, found] of languages.getDiagnostics()) {
        for (const { message, range } of found) {
          report(`     ${basename(uri.path)}:${range.start.line + 1}: ${message}`);
        }
      }
    }
  }
  const mebibytes = (process.memoryUsage().rss - bytes) / 1024 / 1024;
  report(`the extension host took ${mebibytes.toFixed(0)} MiB more`);
  if (failures > 0) throw new Error(`${failures} failed`);
};
