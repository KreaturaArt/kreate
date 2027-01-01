# Ziggy proposals

Changes kreate would like to propose to [Ziggy](https://ziggy-lang.io) upstream. Until they
land, kreate works around each one (spec §3.6), or takes it from KreaturaArt's fork (spec
decision 85). Proposals 1, 3 and 4 are open upstream as pull requests, and kreate has all three
from the fork. Proposal 2 was dropped (spec decision 84); its number stays, so the
others keep theirs.

Each finding was checked with stock `ziggy` 0.3.0.

## 1. Doc comments on every top-level declaration

Upstream: [kristoff-it/ziggy#96](https://github.com/kristoff-it/ziggy/issues/96), with the
pull request [#98](https://github.com/kristoff-it/ziggy/pull/98), in KreaturaArt's fork since
`88a0904`.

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

## 2. Importing a schema from another (dropped)

Dropped on 2027-01-01 by the maintainer (spec decision 84). It would have let a schema name
the types of another, so a union that two data files share is declared once.

**Why not.** What it would save is small and already checked. The samples hold one copy, the
five cases of `NodeKind` in `samples/road/events.ziggy-schema`, and kreate merges identical
copies into one enum and reports a difference at both places (spec §3.6.5). A field marked
`/// kreate: item NAME` needs no copy at all. What it would cost is large: syntax, paths and
cycles in Ziggy; a `kreate_data` decode that needs other schemas' bytes besides its one
schema and document; a linker, hot reload and watcher that follow imports; and definitions
across files in the language server and the grammars. Stock `ziggy check` checking an item
field's cases would be the one gain.

## 3. `?any`, an `any` field that may be left out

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

**Proposal.** `?any`: an `any` field that may be left out, as a `?T` field may. It accepts
the same values as `any`; only a document may leave it out. A plain `any` keeps today's
rules. The maintainer chose this on 2027-01-01 over the first proposal here, that any `any`
field may be left out and reads as `null` (spec decision 85): the schema then says which
fields may be missing, as it does for every other type.

Pull request: [kristoff-it/ziggy#99](https://github.com/kristoff-it/ziggy/pull/99), in
KreaturaArt's fork since `cacbe9d`, which kreate pins.

**In kreate** (spec §3.6.3–4): a `?any` marked `kreate: item NAME` that is left out or
`null` holds no item and reads as the empty set. The Zig bindings give it `?NAME`, and a
core's Zig type decodes it into an optional.

## 4. Field defaults

Upstream: [kristoff-it/ziggy#97](https://github.com/kristoff-it/ziggy/issues/97), with a
smaller example than the one below, and the pull request
[#105](https://github.com/kristoff-it/ziggy/pull/105), in KreaturaArt's fork since `5c3c836`.
The last two parts, **For kreate** and **Until then**, are kreate's own and were not sent.

The pull request accepts more than rule 1 below: a list (`[1, 2]`, nested too), a multiline
string, and a default on an `any` field. A struct or a map still can't be a default, and
Ziggy's type checker requires a Zig field to give the same default as the schema.

**Today.** A schema field has no default value. A document may leave out a `?T` field, a
`[]T` and a `{:}T`; any other field must be written in every document:

```ziggy-schema
$ = Root

struct Root {
    cost_gold: int,
    gain_gold: ?int,
    tags: []bytes,
}
```

```text
missing.ziggy:1:20 schema: missing field 'cost_gold'
```

for the document `.{ .gain_gold = 15 }`; `.{ .cost_gold = 10 }` passes. A default,
`cost_gold: int = 0`, fails with `d.ziggy-schema:4:20 unexpected token`.

Ziggy's own Zig deserializer already has defaults: a field that a document leaves out takes
the Zig struct field's default (`finalizeStruct`, `src/Deserializer.zig`). So
`struct { cost_gold: i64 = 0, gain_gold: ?i64 = null }` decodes `.{ .gain_gold = 15 }` with
`cost_gold == 0`, and without the `= 0` it fails with `error.MissingField`. The schema can't
say what the Zig type says, and `ziggy check` refuses a document that the deserializer reads.

**Why.** Tables of entries that mostly share a value. A card game's outcomes, each a cost and
a gain (`samples/cardgame-workflow/outcomes.ziggy` before defaults):

```ziggy
{
    "pay_ferryman": .{ .cost_gold = 10, .cost_candles = 0, .gain_gold = 0 },
    "swim_across": .{ .cost_gold = 0, .cost_candles = 1, .gain_gold = 0 },
    "rest_by_fire": .{ .cost_gold = 0, .cost_candles = 0, .gain_gold = 0 },
    "take_lantern_moth": .{ .cost_gold = 0, .cost_candles = 0, .gain_gold = 0, .cards_given = [.lantern_moth] },
    "sell_the_lantern": .{ .cost_gold = 0, .cost_candles = 0, .gain_gold = 15 },
}
```

Of its fifteen numbers, three mean something, and they are hard to find among the zeros. A
`?int` lets the zeros go, but then every reader handles `null` where the data means 0, and a
document may still write `.cost_gold = null`, a value nobody means.

**Proposal.** A struct field may give a default after `=`, as a Zig struct field does:

```ziggy-schema
struct Outcome {
    /// Gold the choice costs.
    cost_gold: int = 0,
    cost_candles: int = 0,
    gain_gold: int = 0,
}
```

```ziggy
{
    "pay_ferryman": .{ .cost_gold = 10 },
    "swim_across": .{ .cost_candles = 1 },
    "rest_by_fire": .{},
    "take_lantern_moth": .{ .cards_given = [.lantern_moth] },
    "sell_the_lantern": .{ .gain_gold = 15 },
}
```

1. **What a default is.** A value written as in a document, of the field's type, holding no
   struct, array or map: an integer, a float (an integer is a float, as in a document), `true`
   or `false`, a string, a union case (`.fight`, or `.shop(2)` for a case with a value), or
   `null` for a `?T` field. A default that doesn't fit its type is an error in the schema,
   reported where the default is written.
2. **Which fields.** Any struct field but `any`, `[]T` and `{:}T`. An `any` field has no type
   to check a default against (see proposal 3), and a list or a map that is left out is
   accepted already.
3. **What changes for a document.** A document may leave out a field with a default, and
   `ziggy check` accepts it. A field it writes is checked as today: a default never makes
   `null` acceptable for a field that isn't `?T`.
4. **What a reader sees.** The default is the value of the left-out field. Ziggy's Zig
   deserializer doesn't read schemas, so a Zig type whose field should have a schema's
   default declares it too (`cost_gold: i64 = 0`); a schema and a Zig type then say the same
   thing, which today they can't.
5. **Tools.** `ziggy fmt` keeps a default where it is written: `name: Type = value,`. The
   language server shows a field's default in its hover and its completion, and the
   tree-sitter grammar of schemas learns it.
6. **Compatibility.** This only accepts more. `=` after a field's type is a syntax error
   today, so no schema that parses changes meaning, and no document that passes fails.

One thing the issue should ask upstream: the deserializer reads `null` as the Zig default
for a non-optional field that has one (`.{ .cost_gold = null }` gives 0), which rule 3
would have `ziggy check` refuse. Either behaviour is fine for this proposal; the two tools
should agree.

**For kreate** (issue d46bcc1), on untranslated fields only: a default on a field marked
`text`, `plural`, `template`, `area` or `character` is a link error, so translations and
the host's paths stay where the data file writes them. Nor does kreate take a string or a
list as a default, as a decode's memory is sized by the document's bytes (spec decision 87).

1. Spec §3.6.4: a left-out field with a default reads as its default. A story reads it as
   any other value, with none of the run-time errors of reading a `null`.
2. `kreate_data` reads defaults in its schema reader and fills them in when it decodes; a
   core's Zig type that gives its own default must give the same one, or decode reports the
   difference, as it reports any other disagreement (`agree.zig`).
3. The Zig bindings (§11.3.3) write the default onto the generated struct field.
4. kreate's language server shows the default in a field's hover; `kreate fmt` has nothing
   to do, as data files are Ziggy's to format.
5. The samples drop their zeros: `outcomes.ziggy` writes three numbers instead of fifteen.

**Until then,** data files write every value. A kreate marker (`/// kreate: default 0`)
was weighed and left out: stock `ziggy check`, the Ziggy language server and every Ziggy
reader but kreate's would still require the field, so a data file would pass in one tool and
fail in the next.
