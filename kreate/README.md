# kreate

The kreate package: the compiler, the runtime and `kreate_data`, kreate's Ziggy reader, for
the language of [design/spec.md](../design/spec.md). It is pure Zig: it is fed byte slices and
does no I/O, and nothing allocates after startup ([TIGER_STYLE.md](../TIGER_STYLE.md)).

| Module | What it is | Spec |
|---|---|---|
| `kreate_data` | decodes one Ziggy document into a type the caller declares, checked against its schema | §3.6, §11.3.4 |
| `compiler` | imports a story's files and links them (a stub until M2) | §13.2 |
| `runtime` | plays a linked story (a stub until M4) | §8, §11 |

`src/core` holds what they share: the limits of §13.1 and a bounded stack.

```sh
mise //kreate:ci        # zig build ci: fmt, lint, build, every test
zig build test          # from kreate/
zig build lint          # TigerStyle checks (tools/lint.zig, adapted from inkz)
```
