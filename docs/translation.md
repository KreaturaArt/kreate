# Translating a story

How a story gets into another language, and who does what: the writers and card designers, the
localisation lead, the translators, and the programmers of the game's core. The reference is
[design/spec.md](../design/spec.md), §10 for translation, §3.6.11 for a card's rules text and
§11.3.3 for the Zig core.

Three samples are in German:

- [samples/cardgame-workflow](../samples/cardgame-workflow/README.md): lines, titles, card names,
  rules texts and the game's own strings, with the core that shows them, a grammar table, some
  lines in Austrian German, and most examples here;
- [samples/cabin](../samples/cabin): a grammar table for a card's name in the accusative;
- [samples/stair](../samples/stair): prices in titles, and a relic's name in lines that do without a
  grammar table.

Their German is a draft: it shows how the tools work.

## The way of a text

```text
story.krt, cards.ziggy ── kreate lines ──▶ l10n/lines.ziggy   the line IDs
        │                                  l10n/story.pot     every text, for a tool that wants one
        └──────────────── kreate export de ──▶ de.po, .csv or .xlf ──▶ the translators
                                                                          │
l10n/de.po ◀──────────────── kreate import de FILE ◀──────────────────────┘
        │
        └── kreate build, kreate.addStory ──▶ story.kreate.bin, with a pack of each language
```

`l10n/de.po` is the German, and only `kreate import` writes it. `l10n/lines.ziggy` and
`l10n/story.pot` are only written by `kreate lines`. All of `l10n/` is committed, but for a file
that `kreate export` wrote for the translators.

The languages stand in the manifest, the one the story is written in first:

```ziggy
.languages = ["en", "de", "de_AT"],
```

## Writers and card designers

You write in one language and never run a translation tool. `kreate init` gave the repository a
pre-commit hook that runs `kreate lines`, so each new line, title and marked field gets its ID
with your commit. What you can do for the translators:

- **Write whole sentences.** A text joined from pieces reads well in English and breaks in a
  language with another word order.
- **Leave a note** where the English could mean two things. A `///` line under a text goes to the
  translators with it, as do a character's note and a schema field's doc comment:

  ```krt
  cue first once
      hollis: (leaning) | Blood for the board. {@em: Every card you spend} pays for a stronger one.
      /// The first sacrifice of the profile, whatever the card.
  end cue
  ```

- **Count with `{@plural(n): card / cards}`**, or `@plural_of` for a name from the data. Another
  language may have one form or six, and its translation gives its own.
- **Fixing a typo** makes the translations of that text stale. If its meaning is the same, say so
  before the commit: `kreate lines --check` names the text's ID, and `kreate lines --minor 2BEDJ`
  keeps its translations as they are.
- **Moving and renaming** cost nothing: a text keeps its ID as it moves within its cue, and a
  cue or an area that is renamed takes its texts' IDs along.

### A card's rules text

Its numbers change while the game runs, so the core fills them in. Write the whole sentence in the
data, with a slot for each number:

```ziggy
.rules = "Deals {damage} damage to the card across from it.",
```

The slots are the fields of the struct that the schema's marker names
(`/// kreate: template CardText 120`), and the programmers own that. A template may hold:

| Form | For |
|---|---|
| `{damage}` | a number, a text or a truth the core gives |
| `{summons.name}` | a marked text of the card the core gives |
| `{@plural(draws): card / cards}` | the word that goes with a number |
| `{@plural_of(draws, summons.plural)}` | the card itself, counted |
| `{@field(grammar, summons, "accusative")}` | the card's name in another form, from a table |
| `{if burns: Burns. / Stays.}` | a choice by a truth |
| `{@em: Burns}` | emphasis |

- Never write a number that the rules work out: `Deals 1 damage` is wrong as soon as a buff is on
  the card.
- Write no article before a name from a slot. "Summon a {summons.name}" gives "a Owl", and a German
  article depends on the card. "Summon this card: {summons.name}." works in every language.
  A translation may read [a grammar table](#a-name-in-another-case) instead.
- Check it with a line of a story test:
  `expect render cards.stoat.rules(damage = 3) | Deals 3 damage to the card across from it.`

The spec's guide rule on this is §18.16.

## The localisation lead

**A new language** is its code in the manifest and nothing else. `kreate build` then makes its
pack, whose texts are all the source's until some are translated.

**A region's language**, `de_AT`, needs only the lines that it says its own way: it has the rest from
`de`, if the manifest names that too. Its count of texts not translated stays high, and is fine.

**To send texts out:**

```sh
kreate export de -o de.po                    # for a PO editor
kreate export de --format xliff -o de.xlf    # XLIFF 2.0, for a CAT tool
kreate export de --format csv -o de.csv      # for a spreadsheet
```

An export has the whole story: what is translated, what isn't, and what is **fuzzy**, that is
translated from an older text, which stands beside it. It changes no file of the story, so make one
whenever you need it.

**To take texts back:**

```sh
kreate import de de.po
```

It checks each text and takes those that hold. One that breaks a rule is told at its line of the
file, and the command fails, with the others taken:

```text
de.po:381: 2BEDJ: 'x' is not declared
```

Commit `l10n/de.po`. A text that changed since the export is taken as well, and is fuzzy, but never
in the place of a translation of the new text.

**To see how far a language is:**

```sh
$ kreate import --check
de: 48 texts, 47 translated, 1 fuzzy, 0 not translated
```

**To read a language as the player does:**

```sh
$ kreate preview de
wrote l10n/preview/de: 6 files, 58 of 58 texts translated
```

It writes the story's files with the German in place of the English, so the translator sees each
text between the ones before and after it, under the conditions it shows. A comment has the ID to
find it by in the catalog, and the source text:

```krt
    cue remark
        // 784WT: A fair price.
        @shuffle: hollis: (dry) | Ein fairer Preis.
```

A card's name has the lines that print it there as well (`// printed by table/table.krt:22`).
Change nothing in `l10n/preview/`, as the next run writes it anew, and don't commit it.

**To see how much there is, and how far it is:**

```sh
$ kreate stats --language de
texts               number    words  characters   in de        words  characters
lines                   29      197        1005    100 %        206        1188
…
```

It counts by character and by folder too. Without `--language` it counts the story alone. All the
choices of a line count, and a `{value}` doesn't (spec §11.4.7).

**To record a language's voices:**

```sh
$ kreate voice --language de
wrote l10n/voice/de: 2 files, 23 takes, 5 lines to look at, without a take's name
```

Without `--language` it is the language the story is written in. Each character has a spreadsheet,
`l10n/voice/de/characters/hollis.csv`, and what nobody speaks is in `narration.csv`. A row is one
recording: its name, its words, the tone, and what the translators are told of the line. A line
with choices has a row for each way it can read, and one with a card's name a row for each card:

| take | text |
|---|---|
| `7D366` | Karten auf den Tisch. |
| `K7Q2M.1` | Es gießt. |
| `K7Q2M.2` | Es ist trocken. |
| `P3X9A.moth` | Die Motte flattert davon. |

Save each recording under the take's name: `K7Q2M.2.ogg`. A row without a name prints a number or
the like, and nobody records every number: play it without a voice, or ask the writer to say it
without the number.

Commit the lists that you recorded from. After the texts changed, run it again: the difference is
what to record anew.

**What the player sees** while a translation isn't whole:

| The text is | It shows |
|---|---|
| translated | the translation |
| changed since it was translated | the old translation, until a new one comes, if it still fits; else the source's text |
| marked fuzzy by hand in the catalog | the source's text |
| not translated, or its translation breaks a rule | the source's text (`de_AT` tries `de` first) |

A strict build, as a release is, refuses a text without a line ID, a fuzzy one, and one that breaks
a rule. One without a translation it lets through.

**In CI**, `kreate lines --check` fails when somebody committed a text without its ID, and `kreate
import --check` when a translation breaks a rule, say because a function that it calls is gone. A
fuzzy text fails neither.

**A mod** is a folder of data files that the game puts in the place of the story's, each at the path
of the one it replaces: `mods/winter/cards.ziggy` for `cards.ziggy`. It stands beside the story, not
in it. A text that the mod leaves as it was keeps the story's translation. The ones it changed have
IDs, a template and catalogs in the mod's own `l10n/`, by the same commands:

```sh
kreate lines story --mod mods/winter                 # first, and after each change
kreate export de story --mod mods/winter -o de.po
kreate import de de.po story --mod mods/winter
kreate build story --mod mods/winter                 # mods/winter.kreate.bin
```

Whoever makes the mod runs them, and needs the story's folder for it. What a mod can't change:
scripts, schemas, and the keys of a map that is an enum. [samples/mods/deep_winter/](../samples/mods/deep_winter/) is one.

**Two branches** that both add texts merge without a conflict as a rule. Where git reports one in
`l10n/lines.ziggy`, `kreate lines --merge` resolves it. A conflict in `l10n/story.pot` needs only
another `kreate lines`.

## Translators

Each text comes with where it stands, who speaks and how, when it shows, the writer's notes and its
longest length:

```po
#. cards › moth · template 3 of 3 · rules
#. at most 120 characters
#. note: The rules text under the card's art, 120 code points at most in every language.
#. slot draws (int): How many cards the player draws for spending it.
#. one text for each form of @plural(draws)
msgctxt "4WAS5"
msgid "Flies past the card in its way. Spend it to draw {draws} card."
msgid_plural "Flies past the card in its way. Spend it to draw {draws} cards."
msgstr[0] "Fliegt an der Karte im Weg vorbei. Opfere sie, um {draws} Karte zu ziehen."
msgstr[1] "Fliegt an der Karte im Weg vorbei. Opfere sie, um {draws} Karten zu ziehen."
```

A CSV file has all of this in its column `about`, and an XLIFF file in a note.

- **What stands in `{ }` is the game's**: a number, a name, a choice. Move it to where your
  language wants it, and don't translate it. A translation without one of its numbers is refused.
  One plural form may do without, if another prints it ("a coin", "{coins} coins"). A name that is
  left out is only reported, in case it was forgotten.
- **Choices are yours**: in `{if raining: It pours / It's dry}`, translate both sides of the `/`.
  You may add an `{if}`, or drop one.
- **Emphasis stays**, its words translated: `{@em: never}` becomes `{@em: nie}`.
- **Plurals**: give the forms your language has, no more and no fewer. A PO file's header and an
  XLIFF text name them. Where a text has `{@plural(n): one / other}` in it as it stands, write
  your forms there, in the order zero, one, two, few, many, other, without those your language
  lacks.
- **A slot of a rules text** may move, and any slot of the list may be used, also one the English
  doesn't print.
- **The length** counts each number of a rules text as 4 characters, and a card's name at its
  longest.

### A name in another case

German needs "den Hasen" where the English prints "Hare". The story has a table for it, which is
data (`grammar.ziggy`), and a line's translation may call the story's function that reads it:

```po
msgid "{card_name(spent)} goes quietly."
msgstr "Der Tisch frisst {akk(spent)}."
```

The table's entries are in the export too, as texts whose ID begins with `data.`, and
`kreate import` writes `l10n/de/grammar.ziggy` from them. To start a language's table, the
localisation lead creates that file empty; the next export has its entries.

A card's rules text calls no function of the story, so it names the table, the slot and the field
itself:

```po
msgid "When it burns out, it leaves {summons.name}."
msgstr "Ist sie abgebrannt, hinterlässt sie {@field(grammar, summons, \"accusative\")}."
```

## Programmers

`kreate.addStory` makes a pack of each language of the manifest, embeds it with the story as one
bundle and gives the bindings an enum of them:

```zig
const bytes = story.bundle();
const size = try kreate.Bundle.memory_bytes(bytes, null); // for the story and every pack
const bundle = try kreate.Bundle.load_trusted(bytes, try gpa.alignedAlloc(u8, alignment, size));
// …
try game.story.init(&game, &bundle, story_memory); // the bundle stays as long as the story
try game.story.set_language(.de); // between two steps; .en goes back
```

A menu that waits is offered anew in the new language: draw it again. A language changes only what
is printed. The story runs on the same way, with the same state hash, so saves and replays hold in
every language. `game.story.story.direction()` says which way the language is written.

**The game's own strings** are data with marked fields, `ui.ziggy` say, and in the same catalogs:

```zig
const name = game.story.text(.cards, .stoat, .name); // "Hermelin"
const deck = game.story.text(.ui, .menu, .deck); // "Dein Stapel"
```

A string with a number in it is a template (`"{amount} gold"`), rendered as a card's text is.

`game.story.data(.cards)` is the source language's, whatever the story's is.

**A card's rules text** needs no story. The texts of the linked story render it with the numbers
your rules work out:

```zig
var texts: story.Texts = try .init(&bundle);
try texts.set_language(.de);
var rendered: kreate.Rendered = .{};
var slots = text_slots(card, fight); // a story.data.cards.Card.CardText, by your rules
slots.damage = 3;
try texts.render(.cards, .stoat, .rules, slots, &rendered);
// rendered.text(): "Fügt der Karte gegenüber 3 Schaden zu."
```

- `game.story.texts()` gives texts that follow the playing story's language.
- A slot that the core leaves null is an error only when the text prints it (`error.SlotNull`, with
  the slot's name in `rendered.slot`).
- `rendered.spans()` has the emphasis and styles, `rendered.text()` a `\n` at each line break.
- A replacement of the data (`set_data`) may change a template. One that breaks a rule is refused
  with its place in the file.
- After a reload make the texts again, as they read the story they were made from.

[kreate/test/card_texts.zig](../kreate/test/card_texts.zig) and
[kreate/test/cardgame_languages.zig](../kreate/test/cardgame_languages.zig) are such a core, and
[samples/cardgame-workflow/README.md](../samples/cardgame-workflow/README.md) explains it.

**A voice** is one file per take, and the printed line names its own, whatever choices it came to:

```zig
const take = output.text_of(line.take); // "K7Q2M.2", or empty when it has none
// voice/{line.language}/{take}.ogg
```

`line.language` is the language of the line's words, which is the story's own for a line that
isn't translated yet.

**A mod's file** goes in the place of the story's with `set_data`. The texts that it leaves as they
were keep their translations. The others get theirs from the bundle that came with the mod, which
has a pack for each of its languages:

```zig
_ = try game.story.set_data(.relics, bytes, data_memory, &.{});
const size = try kreate.ModBundle.memory_bytes(mod_bytes, null); // of winter.kreate.bin
const mod_memory = try gpa.alignedAlloc(u8, alignment, size);
const mod = try kreate.ModBundle.load(mod_bytes, mod_memory, null);
try game.story.translate_data(.relics, mod.packs);
```

Keep both memories as long as the file stands. A pack that was made of other bytes than the file's
is refused (`error.PackOfAnotherFile`): build the mod again. An update of the game leaves it valid
([data_pack_format.md](data_pack_format.md)).

**Without `addStory`**, `kreate build` writes `story.kreate.bin`. The host loads it with
`kreate.Bundle.load`, and `kreate.Story` takes its packs, `story.set_language(bundle.pack("de"))`
([bundle_format.md](bundle_format.md)).
