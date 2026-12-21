# Ziggy proposals

Changes kreate would like to propose to [Ziggy](https://ziggy-lang.io) upstream. Until they
land, kreate works around each one (spec §3.6). Nothing here has been sent upstream yet.

Each finding was checked with stock `ziggy` 0.3.0, the version the repository pins.

## 1. Doc comments on every top-level declaration

**Today.** A schema may put a doc comment on the first declaration after `$ = …` and on
declarations nested in a struct. A doc comment on any later top-level declaration fails:

```ziggy-schema
$ = Root

/// first
struct Root {
    kind: Kind,
}

/// second
union Kind {
    a,
    b,
}
```

```text
f.ziggy-schema:8:1 unexpected token
```

**Why kreate cares.** kreate's markers are doc comments (`/// kreate: enum`, spec §3.6.3).
So every schema with markers nests its types inside the root struct, which makes schemas
deeper than they need to be and is a rule writers and designers have to learn.

**Proposal.** Accept a doc comment before every top-level `struct` and `union`, as before
the first one. This change only accepts more: no schema that parses today changes meaning.

**Once it lands,** drop the note in spec §3.6.3, and let the samples and templates declare
their types at the top level.

## 2. Importing a schema from another

**Today.** A schema can't name types from another schema. A type that two data files share
must be declared in both.

**Why kreate cares.** The game's shared enums live in an enum schema (`game.ziggy-schema`,
spec §3.6.5). A data file whose fields hold one of them redeclares the union:
`samples/road/events.ziggy-schema` repeats `NodeKind` from `samples/road/game.ziggy-schema`.
kreate merges identical redeclarations and reports any difference (§3.6.5), but the copies
still have to be kept in step by hand. The other workaround, an `any` field marked
`/// kreate: item NodeKind` (`samples/cardgame-workflow/events.ziggy-schema`), avoids the copy but
leaves stock `ziggy check` checking only that the value is an enum literal.

**Proposal.** An import at the top of a schema, resolved relative to the file:

```ziggy-schema
const game = @import("game.ziggy-schema");

$ = {:}Event

struct Event {
    kind: game.NodeKind,
    weight: int,
}
```

The imported file's root type is not used, only its named types. An import cycle is an
error. The exact syntax is upstream's call; this one follows Zig.

**Once it lands,** drop the redeclaration rule of spec §3.6.5 and the duplicate unions in
the samples.

## 3. Optional `any`

**Today.** `?any` is a syntax error:

```ziggy-schema
$ = Root

/// first
struct Root {
    kind: ?any,
}
```

```text
g.ziggy-schema:5:11 unexpected token
```

**Why kreate cares.** A field that refers to an item of an enum made from a map's keys is an
`any` field marked `/// kreate: item NAME` (spec §3.6.3, §3.6.5), because Ziggy has no type
for "a key of that map". Such a field can't be left empty: a card that grows into nothing
can't say `.grows_into = null`.

**Proposal.** Allow `?any`, as `?T` is allowed for every other type.

**Once it lands,** allow `?any` with the `item` marker in spec §3.6.3. Until then, a schema
uses an unmarked union with a `none` case, or an array (`[]any`) that may be empty.
