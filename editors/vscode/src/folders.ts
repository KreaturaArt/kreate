// The editor's folders as the server under WASI sees them: each at a path of its own, however
// it is called on the disk or wherever it is, and nothing beside them.

/** What a `vscode.Uri` and one made here share. */
export interface Place {
  readonly scheme: string;
  readonly authority: string;
  readonly path: string;
}

export interface Mount {
  /** Where the server has it, an absolute path without a `/` at its end. */
  readonly mountPoint: string;
  readonly folder: Place;
}

// No path of a disk's, so that a file outside the folders is outside them for the server too.
const mountsRoot = "/story-folders";

/** A path of its own for each folder, by its name. */
export function mountsOf(
  folders: readonly { readonly name: string; readonly uri: Place }[],
): Mount[] {
  const taken = new Set<string>();
  return folders.map(({ name, uri }) => {
    const plain = name.replaceAll(/[/\\]/g, "_").replace(/^\.*$/, "_");
    let own = plain;
    // One name more than there are folders is free.
    for (let count = 2; taken.has(own); count++) own = `${plain} ${count}`;
    taken.add(own);
    return { mountPoint: `${mountsRoot}/${own}`, folder: uri };
  });
}

/** The server's path for a file of the editor's; undefined for one in none of the folders. */
export function pathForServer(mounts: readonly Mount[], file: Place): string | undefined {
  let found: { length: number; path: string } | undefined;
  for (const { mountPoint, folder } of mounts) {
    if (folder.scheme !== file.scheme || folder.authority !== file.authority) continue;
    const rest = pathIn(folder.path, file.path);
    // A folder may be in another: the inner one has the file.
    if (rest === undefined || (found && folder.path.length <= found.length)) continue;
    found = { length: folder.path.length, path: mountPoint + rest };
  }
  return found?.path;
}

/** The editor's file for a path of the server's; undefined for one in none of the folders. */
export function fileForEditor(mounts: readonly Mount[], path: string): Place | undefined {
  for (const { mountPoint, folder } of mounts) {
    const rest = pathIn(mountPoint, path);
    if (rest === undefined) continue;
    const { scheme, authority } = folder;
    return { scheme, authority, path: folder.path.replace(/\/$/, "") + rest || "/" };
  }
  return undefined;
}

/** What follows `folder` in `path`, empty or from a `/` on; undefined for one elsewhere. */
function pathIn(folder: string, path: string): string | undefined {
  const base = folder.replace(/\/$/, "");
  const rest = path.slice(base.length);
  if (rest !== "" && !rest.startsWith("/")) return undefined;
  const start = path.slice(0, base.length);
  if (start !== base && !(hasDrive(base) && sameButForCase(start, base))) return undefined;
  // A root, such as of a disk, has the `/` at its end.
  return path.length === folder.length ? "" : rest;
}

/** Whether it is a path of Windows, where `/C:/Story` and `/c:/story` are one folder. */
function hasDrive(path: string): boolean {
  return /^\/[a-z]:/i.test(path);
}

function sameButForCase(one: string, other: string): boolean {
  return one.toLowerCase() === other.toLowerCase();
}
