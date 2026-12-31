// The extension in a browser, with the built-in server only.

import type { ExtensionContext } from "vscode";
// For its streams, as `vscode-languageclient/node` brings those of node.
import "vscode-languageclient/browser";
import { activateWith, type Api } from "./extension";

export { deactivate } from "./extension";

export function activate(context: ExtensionContext): Promise<Api> {
  return activateWith(context, undefined);
}
