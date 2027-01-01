// Which path the server has a file under (src/folders.ts), and back.

import assert from "node:assert/strict";
import { test } from "node:test";
import { fileForEditor, mountsOf, pathForServer } from "../src/folders.ts";

const file = (path, scheme = "file", authority = "") => ({ scheme, authority, path });
const folder = (name, path, ...rest) => ({ name, uri: file(path, ...rest) });

/** That `there` is where the server has `here`, and that it leads back. */
function assertBoth(mounts, here, there) {
  assert.equal(pathForServer(mounts, here), there);
  assert.deepEqual(fileForEditor(mounts, there), here);
}

test("a file has the path of its folder's mount", () => {
  const mounts = mountsOf([folder("story", "/home/wren/story")]);
  assertBoth(mounts, file("/home/wren/story/fair/fair.krt"), "/story-folders/story/fair/fair.krt");
  assertBoth(mounts, file("/home/wren/story"), "/story-folders/story");
});

test("spaces, umlauts and drive letters stay as they are", () => {
  const mounts = mountsOf([
    folder("Schöne Grüße", "/home/wren/Schöne Grüße"),
    folder("story", "/c:/Users/Wren/story"),
  ]);
  assertBoth(
    mounts,
    file("/home/wren/Schöne Grüße/a b.krt"),
    "/story-folders/Schöne Grüße/a b.krt",
  );
  assertBoth(mounts, file("/c:/Users/Wren/story/fair.krt"), "/story-folders/story/fair.krt");
});

test("a folder of Windows has its files in whatever case VS Code names it", () => {
  const mounts = mountsOf([folder("Story", "/c:/Users/Wren/Story"), folder("disk", "/d:/")]);
  const inStory = "/story-folders/Story/Fair/fair.krt";
  for (const path of ["/C:/Users/Wren/Story", "/c:/users/wren/story"]) {
    assert.equal(pathForServer(mounts, file(`${path}/Fair/fair.krt`)), inStory);
    assert.equal(pathForServer(mounts, file(path)), "/story-folders/Story");
  }
  assert.equal(pathForServer(mounts, file("/D:/fair.krt")), "/story-folders/disk/fair.krt");
  assert.equal(pathForServer(mounts, file("/D:/")), "/story-folders/disk");
  assert.equal(pathForServer(mounts, file("/C:/Users/Wren/Story-2/fair.krt")), undefined);
  // Elsewhere they are two folders.
  const other = mountsOf([folder("story", "/home/wren/story")]);
  assert.equal(pathForServer(other, file("/home/wren/Story/fair.krt")), undefined);
});

test("folders of one name have different mounts", () => {
  const folders = [
    folder("story", "/one/story"),
    folder("story", "/two/story"),
    folder("story 2", "/three/story 2"),
    folder("a/b", "/four"),
    folder("..", "/five"),
    folder("", "/six"),
  ];
  const mounts = mountsOf(folders);
  assert.deepEqual(mounts.map(({ mountPoint }) => mountPoint), [
    "/story-folders/story",
    "/story-folders/story 2",
    "/story-folders/story 2 2",
    "/story-folders/a_b",
    "/story-folders/_",
    "/story-folders/_ 2",
  ]);
  mounts.forEach(({ mountPoint }, index) => {
    const { path } = folders[index].uri;
    assertBoth(mounts, file(`${path}/fair.krt`), `${mountPoint}/fair.krt`);
  });
});

test("the inner of two folders has the file, in any order", () => {
  const outer = folder("game", "/game");
  const inner = folder("story", "/game/assets/story");
  for (const folders of [[outer, inner], [inner, outer]]) {
    const mounts = mountsOf(folders);
    assertBoth(mounts, file("/game/assets/story/fair.krt"), "/story-folders/story/fair.krt");
    assertBoth(mounts, file("/game/assets/readme.krt"), "/story-folders/game/assets/readme.krt");
  }
});

test("a file outside the folders has no path, nor has one beside a folder of its beginning", () => {
  const mounts = mountsOf([folder("story", "/home/wren/story")]);
  for (const path of ["/home/wren/story-2/fair.krt", "/home/wren", "/elsewhere/fair.krt"]) {
    assert.equal(pathForServer(mounts, file(path)), undefined);
    assert.equal(fileForEditor(mounts, path), undefined);
  }
  assert.equal(pathForServer([], file("/home/wren/story/fair.krt")), undefined);
});

test("a folder is of its scheme and its host", () => {
  const mounts = mountsOf([
    folder("story", "/story", "vscode-remote", "ssh-remote+forge"),
    folder("root", "/"),
  ]);
  const remote = file("/story/fair.krt", "vscode-remote", "ssh-remote+forge");
  assertBoth(mounts, remote, "/story-folders/story/fair.krt");
  // The root of a disk is a folder too, with a `/` at its end.
  assertBoth(mounts, file("/story/fair.krt"), "/story-folders/root/story/fair.krt");
  assertBoth(mounts, file("/"), "/story-folders/root");
  assert.equal(pathForServer(mounts, { ...remote, authority: "ssh-remote+other" }), undefined);
});
