# tree-sitter-kreate

A [tree-sitter](https://tree-sitter.github.io/) grammar for kreate, the dialogue language
specified in [design/spec.md](../design/spec.md). It follows the spec's lexical structure (§2)
and grammar (§14). Files end in `.krt` or `.kreate`.

## State

Work in progress: comments and notes only so far. The plan lives in the repository's issues
(`git issue`), under "tree-sitter-kreate: grammar, queries and dvui sample".

## Building and testing

Tool versions are pinned in [mise.toml](mise.toml). `grammar.js` runs in the tree-sitter CLI's
own QuickJS runtime (`TREE_SITTER_JS_RUNTIME=native`), so Node.js is not needed.

```shell
mise run ci            # every check below
mise run generate      # regenerate src/ from grammar.js
mise run test-corpus   # test/corpus
mise run test-c        # C library, with make and CMake
mise run test-zig      # Zig package and its tests
```

## Using it from Zig

`build.zig` builds the parser as a static library and exports the module
`tree-sitter-kreate`, whose `language()` returns the `TSLanguage`. The package brings no
tree-sitter runtime: pass the language to the runtime your application links.

```zig
// build.zig.zon: .tree_sitter_kreate = .{ .path = "path/to/tree-sitter-kreate" },
const kreate = b.dependency("tree_sitter_kreate", .{ .target = target, .optimize = optimize });
module.addImport("tree-sitter-kreate", kreate.module("tree-sitter-kreate"));
```

## License

MIT, as the kreate repository.
