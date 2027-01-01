// The colours of Ziggy's two languages, and that no sample has a part without one.

import assert from "node:assert/strict";
import { globSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";
import { coloursOf, repository } from "./colours.mjs";

/// Each piece of `line` with its colour, but for the brackets and what separates.
async function read(language, line) {
  const [colours] = await coloursOf(language, [line]);
  return colours
    .filter(({ colour }) => !colour.startsWith("punctuation") && colour !== "")
    .map(({ start, end, colour }) => `${line.slice(start, end)} ${colour}`);
}

test("a document's values", async () => {
  assert.deepEqual(await read("ziggy", '"moth": .{ .cost = -1.5, .kind = .curse(null) }, // a'), [
    '"moth" support.type.property-name',
    ".cost variable.other.property",
    "= keyword.operator.assignment",
    "-1.5 constant.numeric",
    ".kind variable.other.property",
    "= keyword.operator.assignment",
    ".curse variable.other.enummember",
    "null constant.language",
    "// a comment.line.double-slash",
  ]);
  assert.deepEqual(await read("ziggy", '["a\\n\\q", .b, true]'), [
    '"a string.quoted.double',
    "\\n constant.character.escape",
    "\\q invalid.illegal",
    '" string.quoted.double',
    ".b variable.other.enummember",
    "true constant.language",
  ]);
  assert.deepEqual(await read("ziggy", '\\\\ a "b" // c'), [
    '\\\\ a "b" // c string.quoted.other.multiline',
  ]);
});

test("a schema's types", async () => {
  assert.deepEqual(await read("ziggy_schema", "$ = {:}Card"), [
    "$ keyword.other.root",
    "= keyword.operator.assignment",
    "{:} keyword.operator.type",
    "Card entity.name.type",
  ]);
  assert.deepEqual(await read("ziggy_schema", "union Kind { plain, curse: ?[]int }"), [
    "union storage.type",
    "Kind entity.name.type",
    "plain variable.other.enummember",
    "curse variable.other.property",
    "?[] keyword.operator.type",
    "int support.type",
  ]);
  assert.deepEqual(await read("ziggy_schema", "struct A { a: int = -2, b: ?bool = null, c: K = .k }"), [
    "struct storage.type",
    "A entity.name.type",
    "a variable.other.property",
    "int support.type",
    "= keyword.operator.assignment",
    "-2 constant.numeric",
    "b variable.other.property",
    "? keyword.operator.type",
    "bool support.type",
    "= keyword.operator.assignment",
    "null constant.language",
    "c variable.other.property",
    "K entity.name.type",
    "= keyword.operator.assignment",
    ".k variable.other.enummember",
  ]);
  assert.deepEqual(await read("ziggy_schema", "    shop: Shop = .open(2.5),"), [
    "shop variable.other.property",
    "Shop entity.name.type",
    "= keyword.operator.assignment",
    ".open variable.other.enummember",
    "2.5 constant.other.value",
  ]);
  assert.deepEqual(await read("ziggy_schema", "    /// kreate: text 16"), [
    "///  comment.line.documentation",
    "kreate: keyword.other.directive",
    " text 16 comment.line.documentation",
  ]);
  assert.deepEqual(await read("ziggy_schema", "        flying,"), [
    "flying variable.other.enummember",
  ]);
});

const samples = globSync("samples/**/*.{ziggy,ziggy-schema}", { cwd: repository });
assert.ok(samples.length > 20);

test("every piece of the samples has a colour, and none is an error", async () => {
  const wrong = [];
  for (const sample of samples) {
    const lines = readFileSync(join(repository, sample), "utf8").split("\n");
    const language = sample.endsWith("schema") ? "ziggy_schema" : "ziggy";
    (await coloursOf(language, lines)).forEach((colours, row) => {
      for (const { start, end, colour } of colours) {
        const piece = lines[row].slice(start, end);
        if (piece.trim() === "" || (colour !== "" && colour !== "invalid.illegal")) continue;
        wrong.push(`${sample}:${row + 1}: '${piece}'`);
      }
    });
  }
  assert.deepEqual(wrong, []);
});
