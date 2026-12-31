// Reads the TextMate grammars of syntaxes/ as VS Code does.

import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import oniguruma from "vscode-oniguruma";
import textmate from "vscode-textmate";

export const extension = join(dirname(fileURLToPath(import.meta.url)), "..");
export const repository = join(extension, "../..");

const wasm = createRequire(import.meta.url).resolve("vscode-oniguruma/release/onig.wasm");
await oniguruma.loadWASM(readFileSync(wasm).buffer);
const registry = new textmate.Registry({
  onigLib: Promise.resolve({
    createOnigScanner: (patterns) => new oniguruma.OnigScanner(patterns),
    createOnigString: (text) => new oniguruma.OnigString(text),
  }),
  loadGrammar: async (scope) => {
    const path = join(extension, `syntaxes/${scope.replace("source.", "")}.tmLanguage.json`);
    return textmate.parseRawGrammar(readFileSync(path, "utf8"), path);
  },
});

/// The innermost scope that has a colour, without the language's name.
function colourOf(scopes) {
  const named = scopes.filter((scope) => !/^(source|meta)\./.test(scope));
  return named.length === 0 ? "" : named.at(-1).replace(/\.(kreate|ziggy|ziggy_schema)$/, "");
}

/// The pieces of each line that have one colour: `{ start, end, colour }`.
export async function coloursOf(language, lines) {
  const grammar = await registry.loadGrammar(`source.${language}`);
  let stack = textmate.INITIAL;
  return lines.map((text) => {
    const result = grammar.tokenizeLine(text, stack);
    stack = result.ruleStack;
    const pieces = [];
    for (const { startIndex, endIndex, scopes } of result.tokens) {
      const end = Math.min(endIndex, text.length);
      const colour = colourOf(scopes);
      if (end <= startIndex) continue;
      if (pieces.at(-1)?.colour === colour) pieces.at(-1).end = end;
      else pieces.push({ start: startIndex, end, colour });
    }
    return pieces;
  });
}
