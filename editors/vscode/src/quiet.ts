// The time without a change after which the server links the story. Under WASI it can't keep
// that time itself, so it is told (`kreate/quiet`, design/spec.md §11.5.10). A native one is
// told too: it passes that over, but the client gives it the changes that it holds back first.

import { workspace } from "vscode";
import { type BaseLanguageClient, type Middleware, NotificationType0 } from
  "vscode-languageclient";

/** As the server's own limits have it. */
const quietMilliseconds = 150;
const quiet = new NotificationType0("kreate/quiet");
/** What is sent of a change, but for one of a text: the client holds that back for longer. */
const changes = new Set([
  "textDocument/didOpen",
  "textDocument/didClose",
  "workspace/didChangeWatchedFiles",
]);

export class Quiet {
  private client: BaseLanguageClient | undefined;
  private timer: ReturnType<typeof setTimeout> | undefined;
  private readonly listener;

  readonly middleware: Middleware = {
    sendNotification: (type, next, params) => {
      if (changes.has(typeof type === "string" ? type : type.method)) this.wait();
      return next(type, params);
    },
  };

  constructor(languages: readonly string[]) {
    this.listener = workspace.onDidChangeTextDocument(({ document }) => {
      if (languages.includes(document.languageId)) this.wait();
    });
  }

  /** Whom to tell. */
  watch(client: BaseLanguageClient): void {
    this.client = client;
  }

  dispose(): void {
    clearTimeout(this.timer);
    this.listener.dispose();
    this.client = undefined;
  }

  private wait(): void {
    clearTimeout(this.timer);
    this.timer = setTimeout(() => {
      // One that is gone, or being stopped, need not know.
      this.client?.sendNotification(quiet).catch(() => {});
    }, quietMilliseconds);
  }
}
