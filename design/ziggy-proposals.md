# Ziggy proposals

Changes kreate would like to propose to [Ziggy](https://ziggy-lang.io) upstream. Until they
land, kreate works around each one (spec §3.6). Proposals 1 and 3 are open upstream; 2 and
4 have not been sent yet.

Each finding was checked with stock `ziggy` 0.3.0, the version the repository pins.

## 1. Doc comments on every top-level declaration

Upstream: [kristoff-it/ziggy#96](https://github.com/kristoff-it/ziggy/issues/96).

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

## 3. Omitting an `any` field

Upstream: [kristoff-it/ziggy#95](https://github.com/kristoff-it/ziggy/issues/95).

**Today.** An `any` field accepts `null`, but it can't be left out, and `?any` is a syntax
error:

```ziggy-schema
$ = Root

struct Root {
    kind: any,
    n: int,
}
```

```text
k2.ziggy:3:1 schema: missing field 'kind'
```

for the document `.{ .n = 1 }`; with `.kind = null` it passes. `kind: ?any` fails with
`unexpected token`.

**Why kreate cares.** A field that refers to an item of an enum made from a map's keys is an
`any` field marked `/// kreate: item NAME` (spec §3.6.3, §3.6.5), because Ziggy has no type
for "a key of that map". Such a field can't be left out: a card that grows into nothing must
still write `.grows_into`.

**Proposal.** A missing `any` field reads as `null`, as a missing `?T` field does. `?any`
stays disallowed, like `??`, since it would add nothing (upstream #80 argues the same for
`?[]`).

**Once it lands,** decide in spec §3.6.3 what an omitted field marked `item` means. Until
then, a schema uses an unmarked union with a `none` case, or an array (`[]any`) that may be
empty.

## 4. Field defaults

**Today.** A schema field has no default value. A `?T` field may be left out and reads as
`null`, and so may a `[]T` or a `{:}T`, which kreate reads as empty; any other field must be
written in every document:

```ziggy-schema
$ = Root

struct Root {
    cost_gold: int,
    gain_gold: ?int,
}
```

```text
o.ziggy:1:20 schema: missing field 'cost_gold'
```

for the document `.{ .gain_gold = 15 }`; `.{ .cost_gold = 10 }` passes. A default,
`cost_gold: int = 0`, fails with `unexpected token`.

**Why kreate cares.** Designers write tables of entries that mostly share a value:
`samples/cardgame-workflow/outcomes.ziggy` writes `.cost_gold = 0, .cost_candles = 0,
.gain_gold = 0` on every outcome, so the one number that matters is hard to see. Making the
fields `?int` lets them be left out, but then every reader, the story's titles and the Zig
core alike, must handle `null` where the game means 0.

**Proposal.** A schema field may give a default after `=`, a literal of the field's type
(`cost_gold: int = 0`). A document may leave such a field out, and it reads as the default. A
field without one keeps today's rules. This only accepts more: no schema or document that
parses today changes meaning.

**Once it lands,** decide in spec §3.6.4 that a left-out field reads as its default, let the
Zig bindings (§11.3.3) give the default to the generated struct field, and drop the zeros
from the samples' data.
