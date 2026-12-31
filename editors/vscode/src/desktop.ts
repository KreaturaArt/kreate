// The extension where programs can be run.

import type { ExtensionContext } from "vscode";
import { LanguageClient } from "vscode-languageclient/node";
import { activateWith, type Api } from "./extension";

export { deactivate } from "./extension";

export function activate(context: ExtensionContext): Promise<Api> {
  return activateWith(context, (command, options) =>
    new LanguageClient("kreate", "kreate lsp", { command, args: ["lsp"] }, options));
}
