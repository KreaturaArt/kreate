// Colours every sample twice, with the TextMate grammar here and with tree-sitter-kreate's
// queries, and compares what each says of every character. VS Code can only use the first, and
// the other editors use the second, so this keeps the two in step.

import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { globSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";
import { coloursOf, repository } from "./colours.mjs";

const treeSitter = join(repository, "tree-sitter-kreate");

/// The TextMate scope, or its start, that stands for each capture. An empty one is for text
/// without a colour of its own.
const scopeOfCapture = {
  "": [""],
  "attribute": ["entity.other.attribute-name"],
  "comment": ["comment.line.double-slash"],
  "comment.documentation": ["comment.line.documentation"],
  "constant": ["variable.other.enummember"],
  "constant.builtin": ["constant.language"],
  "function": ["entity.name.function"],
  "function.builtin": ["support.function"],
  "function.call": ["entity.name.function"],
  "function.macro": ["entity.name.function.event"],
  "keyword": ["keyword.other"],
  "keyword.conditional": ["keyword.control.conditional"],
  "keyword.declaration": ["storage.type"],
  "keyword.operator": ["keyword.operator.logical"],
  "keyword.repeat": ["keyword.control.repeat"],
  "keyword.return": ["keyword.control.flow"],
  "label": ["entity.name.label"],
  "markup.heading": ["markup.heading"],
  "number": ["constant.numeric.integer"],
  "number.float": ["constant.numeric.decimal"],
  "operator": ["keyword.operator"],
  "punctuation.bracket": ["punctuation.section"],
  "punctuation.delimiter": ["punctuation.separator"],
  "punctuation.special": ["keyword.other.sigil"],
  "string": ["string.quoted.double"],
  "string.escape": ["constant.character.escape"],
  "type": ["entity.name.type"],
  "type.builtin": ["support.type"],
  "variable": ["variable.other"],
  "variable.member": ["variable.other.property"],
  "variable.parameter": ["variable.parameter"],
};

/// Of each character of each line, the capture that wins there: the innermost, and of those of
/// one node the last pattern's.
function capturesOf(path, lines) {
  const query = join(treeSitter, "queries/highlights.scm");
  const output = execFileSync("tree-sitter", ["query", "--captures", query, path], {
    cwd: treeSitter,
    encoding: "utf8",
    maxBuffer: 256 * 1024 * 1024,
    stdio: ["ignore", "pipe", "ignore"],
  });
  const line =
    /^ +pattern: +(\d+), capture: \d+ - ([\w.]+), start: \((\d+), (\d+)\), end: \((\d+), (\d+)\)/;
  const found = [];
  for (const text of output.split("\n")) {
    const match = line.exec(text);
    if (!match) continue;
    const [pattern, row, start, endRow, end] =
      [match[1], match[3], match[4], match[5], match[6]].map(Number);
    assert.equal(row, endRow, "every capture is on one line");
    found.push({ pattern, name: match[2], row, start, end });
  }
  assert.ok(found.length > 0, `tree-sitter says something of ${path}`);
  // The widest first, so that what is inside it is written over it.
  found.sort((a, b) => b.end - b.start - (a.end - a.start) || a.pattern - b.pattern);
  // Its columns count bytes.
  const rows = lines.map((text) => new Array(Buffer.byteLength(text)).fill(""));
  for (const { name, row, start, end } of found) rows[row].fill(name, start, end);
  return rows;
}

function stands(scope, capture) {
  assert.ok(capture in scopeOfCapture, `the table has the capture '${capture}'`);
  return scopeOfCapture[capture].some((name) =>
    name === "" ? scope === "" : scope === name || scope.startsWith(`${name}.`));
}

const samples = globSync("samples/**/*.krt", { cwd: repository });
assert.ok(samples.length > 10);

for (const sample of [...samples.sort(), "tree-sitter-kreate/test/highlight/captures.krt"]) {
  test(sample, async () => {
    const path = join(repository, sample);
    const lines = readFileSync(path, "utf8").split("\n");
    const captures = capturesOf(path, lines);
    const colours = await coloursOf("kreate", lines);
    const wrong = [];
    lines.forEach((text, row) => {
      for (const { start, end, colour } of colours[row]) {
        for (let index = start; index < end; index++) {
          if (/\s/.test(text[index])) continue;
          const capture = captures[row][Buffer.byteLength(text.slice(0, index))];
          if (stands(colour, capture)) continue;
          const word = text.slice(start, end);
          wrong.push(`${sample}:${row + 1}:${index + 1}: '${word}' is ${colour || "text"}, ` +
            `and in tree-sitter ${capture || "text"}`);
          break;
        }
      }
    });
    assert.deepEqual(wrong, []);
  });
}

test("what isn't closed ends where something new starts", async () => {
  const cases = [
    ["function price_of(spice", "cue greet"],
    ["if coins", "| Text."],
    ["if coins", "go market"],
    ["go market(day = (1", "end cue"],
    ["weigh((1", "do ? Title"],
    ["mara: | {if coins", "cue greet"],
    ["mara: | {coins: a / b", "# mood: calm"],
    ["on talk(mara", "area market"],
    ["with market", "var a = 1"],
    ['play("bell', "do ? Title"],
  ];
  for (const [open, next] of cases) {
    const [, colours] = await coloursOf("kreate", [open, next]);
    const [alone] = await coloursOf("kreate", [next]);
    assert.deepEqual(colours, alone, `${open} / ${next}`);
  }
});
