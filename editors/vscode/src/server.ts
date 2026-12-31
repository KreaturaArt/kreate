// kreate's language server as WebAssembly, in the host of `ms-vscode.wasm-wasi-core`
// (design/spec.md §11.5.10).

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

/** How long a server that was told to stop may take. */
const stopMilliseconds = 2000;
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
  stderr.onData(linesTo((line) => log.info(line)));
  const input = new Input(stdout);
  const terminate = () => {
    process.terminate().catch((failure) => log.error(`the server doesn't stop: ${failure}`));
  };
  let isRunning = true;
  let grace: ReturnType<typeof setTimeout> | undefined;
  const writer = new Writer(new Output(stdin), () => {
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

/** Takes text in pieces and gives its lines to `take`. */
function linesTo(take: (line: string) => void): (bytes: Uint8Array) => void {
  const decoder = new TextDecoder();
  let rest = "";
  return (bytes) => {
    const lines = (rest + decoder.decode(bytes, { stream: true })).split("\n");
    rest = lines.pop() ?? "";
    for (const line of lines) take(line);
  };
}

/** A writer that says when it is no longer needed. */
class Writer extends WriteableStreamMessageWriter {
  constructor(output: RAL.WritableStream, private readonly onDispose: () => void) {
    super(output);
  }

  override dispose(): void {
    super.dispose();
    this.onDispose();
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
