// The languages' settings (*.language-configuration.json) against the samples, which `kreate
// fmt` has laid out.

import assert from "node:assert/strict";
import { existsSync, globSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";
import { extension, repository } from "./colours.mjs";

function settingsOf(language) {
  const path = join(extension, `${language}.language-configuration.json`);
  return JSON.parse(readFileSync(path, "utf8"));
}

test("after a line that opens a block, the next one is indented", () => {
  const rules = settingsOf("kreate").indentationRules;
  const opens = new RegExp(rules.increaseIndentPattern);
  const closes = new RegExp(rules.decreaseIndentPattern);
  const wrong = [];
  for (const sample of globSync("samples/**/*.krt", { cwd: repository })) {
    let above = null;
    readFileSync(join(repository, sample), "utf8").split("\n").forEach((line, row) => {
      if (line.trim() === "") return;
      if (above === null) above = line;
      const deeper = line.search(/\S/) - above.search(/\S/);
      const place = `${sample}:${row + 1}: ${line}`;
      // Whether an extern routine has a body, or a branch an `also:`, its line doesn't say.
      const isTold = !/^\s*extern routine\b/.test(above) && !/^\s*also:/.test(line);
      if (deeper > 0 && isTold && !opens.test(above)) wrong.push(`${place}\n  after ${above}`);
      if (closes.test(line) && deeper > 0) wrong.push(place);
      above = line;
    });
  }
  assert.deepEqual(wrong, []);
});

test("a word is a name without its dot, or one of a text", () => {
  const { pattern, flags } = settingsOf("kreate").wordPattern;
  const words = "go market.wren(n1 = .pepper) | Schöne Grüße".match(new RegExp(pattern, `g${flags}`));
  assert.deepEqual(words, ["go", "market", "wren", "n1", "pepper", "Schöne", "Grüße"]);
});

test("the settings are ones that VS Code reads", () => {
  for (const language of ["kreate", "ziggy", "ziggy_schema"]) {
    const settings = settingsOf(language);
    assert.ok(settings.comments.lineComment.startsWith("//"));
    for (const [open, close] of settings.brackets) assert.equal(open.length + close.length, 2);
  }
});

test("the manifest names what is there", () => {
  const manifest = JSON.parse(readFileSync(join(extension, "package.json"), "utf8"));
  const { grammars, languages, configurationDefaults } = manifest.contributes;
  const ids = languages.map(({ id }) => id);
  assert.deepEqual(grammars.map(({ language }) => language), ids);
  assert.deepEqual(Object.keys(configurationDefaults), ids.map((id) => `[${id}]`));
  for (const defaults of Object.values(configurationDefaults)) {
    const formatter = `${manifest.publisher}.${manifest.name}`;
    assert.equal(defaults["editor.defaultFormatter"], formatter);
  }
  for (const { configuration } of languages) assert.ok(existsSync(join(extension, configuration)));
  assert.ok(existsSync(join(extension, manifest.icon)));
  for (const { path, scopeName, tokenTypes } of grammars) {
    const grammar = readFileSync(join(extension, path), "utf8");
    assert.equal(JSON.parse(grammar).scopeName, scopeName);
    for (const scope of Object.keys(tokenTypes ?? {})) assert.ok(grammar.includes(`"${scope}"`));
  }
});
