# Samples

The kreate samples the language was evaluated with, written in the final design
([design/spec.md](../design/spec.md)). Each but the showcase, cabin/, stair/, road/ and
cardgame-workflow/ rewrites an ink original from [design/](../design/README.md) and keeps
its text and the behaviour a player sees.

| Sample | ink original | Covers |
|---|---|---|
| [00_showcase.krt](00_showcase.krt) | none | one short scene with every construct tree-sitter-kreate highlights |
| [01_last_ferry.krt](01_last_ferry.krt) | [01_last_ferry.ink](../design/01_last_ferry.ink) | text, tags, glue, options and their lifetimes, `ask`, histories, inline variations |
| [02_market_days/](02_market_days/02_market_days.krt) | [02_market_days.ink](../design/02_market_days.ink) | variables, tuning and lookup tables as Ziggy data beside the story, arithmetic, effects, functions, routines |
| [03_lighthouse_night/](03_lighthouse_night/03_lighthouse_night.krt) | [03_lighthouse_night.ink](../design/03_lighthouse_night.ink) | enums and item sets, set operations, the `@` built-ins over items, room names as data |
| [story/](story/) | [04_lantern_fair.ink](../design/04_lantern_fair.ink) | a story in three levels (harbour, market, fair): characters, props, game events, barks |
| [cabin/](cabin/) | none | a card game against a game master at a table: Ziggy card data, a profile that outlives attempts, `@reset`, commentary barks with event settings, a talking card, waiting extern routines, text styles, a German translation that prints a card's name in another case |
| [road/](road/) | none | a run along a map of stops with a narrator at the card table, the rules all in a Zig core: `@event` areas, one typed `apply(outcome)` per choice, cards and outcomes as Ziggy maps whose keys are their enum's items, prices read from `outcomes.ziggy`, moments with settings answered by barks |
| [cardgame-workflow/](cardgame-workflow/) | none | the authoring workflow for a game whose rules live in a Zig core, documented in its [README](cardgame-workflow/README.md): who owns which file, setup, a new card from data to line, the checks, translation and release; cards and outcomes keyed by their enum, items that read their entry, moments that declare their data, events and cast keyed by area and character, `kreate: item`, typed parameters, `@event` areas, a recorded test that uses `seen`, rules texts of cards whose numbers the core fills in, the game's own strings, a German translation with a grammar table, and an Austrian one over it |
| [stair/](stair/) | none | a descent through event rooms, played many times: Ziggy relic and room data, extern functions, priced and greyed choices, a fight inside a room, the game's card picker, rooms picked by the game, a German translation |

`story/` is a story folder: [story.krt](story/story.krt) is the root, each subfolder a level,
with its translation lock file ([l10n/lines.ziggy](story/l10n/lines.ziggy)), the template of its
catalogs ([l10n/story.pot](story/l10n/story.pot)) and its story tests ([tests/](story/tests/)).
After a change to its text, `kreate lines samples/story` brings both files up to date; kreate's own
tests fail while they are behind. `cabin/` has them too, and is translated to German
([l10n/de.po](cabin/l10n/de.po)): `kreate export de samples/cabin -o de.po` gives the file a
translator works on, and `kreate import de de.po samples/cabin` takes it back (spec §10.3).
German bends the cards' names: the table `grammar.ziggy` has its forms in
[l10n/de/grammar.ziggy](cabin/l10n/de/grammar.ziggy), which the import writes too (§10.1.7).
`cardgame-workflow/` is in German as well, with a grammar table, its cards' rules texts and the game's
own strings, and a few lines in Austrian German; so is `stair/`, without a table.
[docs/translation.md](../docs/translation.md) is the guide to translating a story.

[mods/deep_winter/](mods/deep_winter/) is a mod of `stair/` (spec §3.6.9, §10.2.8): a
`relics.ziggy` in the place of the story's, with the German of the three texts it changes.
`kreate build samples/stair --mod samples/mods/deep_winter` makes its bundle,
`deep_winter.kreate.bin`, and kreate's own tests play it.

`02_market_days/` and `03_lighthouse_night/` are single-file stories, each alone in its folder
with its data beside it (spec §3.1.1). `cabin/` and `stair/` are story folders too, with Ziggy
data files beside their scripts (spec §3.6); cabin/ also has a cast and
a tag schema, both a manifest (§3.7). Every schema is plain Ziggy, with `/// kreate:`
markers for text, references and story enums, so `ziggy fmt` and `ziggy check` accept every
file, tool files included: each schema stands beside its document, written from kreate's
templates in [design/schemas/](../design/schemas/). `mise run check-data` in
tree-sitter-kreate checks them all with stock Ziggy.

Every sample has story tests (spec §11.2) for what its header and this table say it covers;
each test's comments name it. A folder's tests run with `kreate test cabin`; a one-file
story's are given by name, `kreate test 01_last_ferry.krt tests/01_*.krtest`. kreate's own
tests run them all.

`kreate play` plays a sample in the terminal: `kreate play 01_last_ferry.krt` starts at the
file's first area, `kreate play stair` and `kreate play story` at the start their manifests
name, and `kreate play story --start market.square` where it is told. A number picks an
option, `help` lists the commands and `quit` leaves.

[samples.zig](samples.zig) embeds every `.krt` file here, for the tools that check them:
tree-sitter-kreate's tests and its dvui editor's sample list. A new sample goes into that
list too; `mise run parse-samples` in tree-sitter-kreate fails when one is missing.
