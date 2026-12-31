// kreate's language server as WebAssembly, in the host of `ms-vscode.wasm-wasi-core`: its
// streams, and the quiet time that it can't keep itself (design/spec.md §11.5.10).

import { type ProcessOptions, type Readable, Wasm, type Writable } from "@vscode/wasm-wasi/v1";
import { type ExtensionContext, type LogOutputChannel, Uri, workspace } from "vscode";
import {
  type Disposable,
  Emitter,
  type Message,
  type MessageTransports,
  type RAL,
  ReadableStreamMessageReader,
  WriteableStreamMessageWriter,
} from "vscode-languageclient";
import type { Mount } from "./folders";

/** How long no change may come before the server links the story, as in its own limits. */
const quietMilliseconds = 150;
/** How long a server that was told to stop may take. */
const stopMilliseconds = 2000;
/** The messages after which that time starts anew. */
const changes = new Set([
  "textDocument/didOpen",
  "textDocument/didChange",
  "textDocument/didClose",
  "workspace/didChangeWatchedFiles",
]);

let module: Promise<WebAssembly.Module> | undefined;

/** The server's program, compiled once. */
function load(context: ExtensionContext): Promise<WebAssembly.Module> {
  module ??= (async () => {
    const file = Uri.joinPath(context.extensionUri, "out", "bin", "kreate.wasm");
    return WebAssembly.compile(await workspace.fs.readFile(file) as BufferSource);
  })();
  return module;
}

/** Starts a server that sees `mounts`. What it logs goes to `log`. */
export async function startServer(
  context: ExtensionContext,
  mounts: readonly Mount[],
  log: LogOutputChannel,
): Promise<MessageTransports> {
  const host = await Wasm.load();
  const options: ProcessOptions = {
    stdio: { in: { kind: "pipeIn" }, out: { kind: "pipeOut" }, err: { kind: "pipeOut" } },
    mountPoints: mounts.map(({ mountPoint, folder }) => ({
      kind: "vscodeFileSystem",
      uri: Uri.from(folder),
      mountPoint,
    })),
  };
  const process = await host.createProcess("kreate", await load(context), options);
  const { stdin, stdout, stderr } = process;
  if (!stdin || !stdout || !stderr) throw new Error("the server has no streams");
  const decoder = new TextDecoder();
  stderr.onData((bytes) => {
    const text = decoder.decode(bytes, { stream: true }).trimEnd();
    if (text !== "") log.info(text);
  });
  const input = new Input(stdout);
  const terminate = () => {
    process.terminate().catch((failure) => log.error(`the server doesn't stop: ${failure}`));
  };
  let isRunning = true;
  let grace: ReturnType<typeof setTimeout> | undefined;
  const writer = new QuietWriter(new Output(stdin), () => {
    // Its last message is the one to stop.
    if (isRunning) grace = setTimeout(terminate, stopMilliseconds);
  });
  // Not awaited: it runs until the server ends.
  process.run().then(
    (status) => {
      if (status !== 0) log.error(`the server ended with status ${status}`);
    },
    (failure) => log.error(`the server failed: ${failure}`),
  ).finally(() => {
    isRunning = false;
    clearTimeout(grace);
    writer.dispose();
    input.close();
  });
  return { reader: new ReadableStreamMessageReader(input), writer };
}

/** Writes the client's messages, and says when none of a change came for a while. */
class QuietWriter extends WriteableStreamMessageWriter {
  private timer: ReturnType<typeof setTimeout> | undefined;

  constructor(output: RAL.WritableStream, private readonly onDispose: () => void) {
    super(output);
  }

  override async write(message: Message): Promise<void> {
    if (changes.has((message as { method?: string }).method ?? "")) this.wait();
    return super.write(message);
  }

  override dispose(): void {
    clearTimeout(this.timer);
    super.dispose();
    this.onDispose();
  }

  private wait(): void {
    clearTimeout(this.timer);
    this.timer = setTimeout(() => {
      const quiet = { jsonrpc: "2.0", method: "kreate/quiet" };
      // A server that is gone has said so elsewhere.
      super.write(quiet).catch(() => {});
    }, quietMilliseconds);
  }
}

/** The events of a stream that the host doesn't tell of. */
class Events {
  private readonly errors = new Emitter<[Error, Message | undefined, number | undefined]>();
  private readonly closes = new Emitter<void>();
  private readonly ends = new Emitter<void>();
  readonly onError = this.errors.event;
  readonly onClose = this.closes.event;

  onEnd(listener: () => void): Disposable {
    return this.ends.event(listener);
  }

  close(): void {
    this.ends.fire();
    this.closes.fire();
  }
}

class Input extends Events implements RAL.ReadableStream {
  constructor(private readonly stream: Readable) {
    super();
  }

  onData(listener: (data: Uint8Array) => void): Disposable {
    return this.stream.onData(listener);
  }
}

class Output extends Events implements RAL.WritableStream {
  constructor(private readonly stream: Writable) {
    super();
  }

  write(data: Uint8Array | string): Promise<void> {
    return typeof data === "string" ? this.stream.write(data, "utf-8") : this.stream.write(data);
  }

  end(): void {}
}
