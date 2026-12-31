// kreate for VS Code: starts the language server and keeps it running with the folders that
// are open.

import {
  commands,
  type ExtensionContext,
  type LogOutputChannel,
  Uri,
  window,
  workspace,
} from "vscode";
import { type BaseLanguageClient, LanguageClient, type LanguageClientOptions } from
  "vscode-languageclient";
import { fileForEditor, type Mount, mountsOf, pathForServer } from "./folders";
import { Quiet } from "./quiet";
import { startServer } from "./server";

const languages = ["kreate", "ziggy", "ziggy_schema"];
const name = "kreate's language server";

/** Makes a client of the program at `path`; undefined where none can be run. */
export type NativeClient = (path: string, options: LanguageClientOptions) => BaseLanguageClient;

/** What the tests ask the extension for. */
export interface Api {
  readonly client: () => BaseLanguageClient | undefined;
}

let client: BaseLanguageClient | undefined;
let quiet: Quiet | undefined;
/** The last start or stop, which the next one waits for. */
let turn: Promise<void> = Promise.resolve();

export async function activateWith(
  context: ExtensionContext,
  nativeClient: NativeClient | undefined,
): Promise<Api> {
  const log = window.createOutputChannel("kreate", { log: true });
  const restart = () => {
    turn = turn.then(async () => {
      await stop();
      quiet = new Quiet(languages);
      client = makeClient(context, log, quiet, nativeClient);
      quiet.watch(client);
      await client.start();
    }).catch((failure) => {
      log.error(`${failure}`);
      window.showErrorMessage(`${name} doesn't start: ${failure}`);
    });
    return turn;
  };
  context.subscriptions.push(
    log,
    commands.registerCommand("kreate.restartServer", restart),
    // A server under WASI has the folders that were open when it started.
    workspace.onDidChangeWorkspaceFolders(restart),
    workspace.onDidChangeConfiguration((change) => {
      if (change.affectsConfiguration("kreate.server")) restart();
    }),
  );
  await restart();
  return { client: () => client };
}

export function deactivate(): Promise<void> {
  turn = turn.then(stop);
  return turn;
}

async function stop(): Promise<void> {
  const last = client;
  client = undefined;
  quiet?.dispose();
  quiet = undefined;
  // One that failed to start, or that ended, can't be stopped.
  await last?.stop().catch(() => {});
}

function makeClient(
  context: ExtensionContext,
  log: LogOutputChannel,
  { middleware }: Quiet,
  nativeClient: NativeClient | undefined,
): BaseLanguageClient {
  const path = workspace.getConfiguration("kreate").get("server.path", "").trim();
  if (path !== "" && nativeClient) {
    const documentSelector = selectorOf(["file"]);
    return nativeClient(path, { documentSelector, middleware, outputChannel: log });
  }
  const folders = workspace.workspaceFolders ?? [];
  const mounts = mountsOf(folders);
  const schemes = new Set(["file", ...folders.map(({ uri }) => uri.scheme)]);
  return new LanguageClient("kreate", name, () => startServer(context, mounts, log), {
    documentSelector: selectorOf([...schemes]),
    middleware,
    outputChannel: log,
    uriConverters: convertersOf(mounts),
  });
}

function selectorOf(schemes: string[]): { scheme: string; language: string }[] {
  return schemes.flatMap((scheme) => languages.map((language) => ({ scheme, language })));
}

/** Between the editor's files and the paths under which the server has them. */
function convertersOf(mounts: Mount[]): LanguageClientOptions["uriConverters"] {
  return {
    code2Protocol: (uri) => {
      const path = pathForServer(mounts, uri);
      return (path === undefined ? uri : Uri.from({ scheme: "file", path })).toString();
    },
    protocol2Code: (value) => {
      const uri = Uri.parse(value);
      const file = uri.scheme === "file" ? fileForEditor(mounts, uri.path) : undefined;
      return file === undefined ? uri : Uri.from(file);
    },
  };
}
