# Samples

The kreate samples the language was evaluated with, written in the final design
([design/spec.md](../design/spec.md)). Each but the showcase rewrites an ink original from
[design/](../design/README.md) and keeps its text and the behaviour a player sees.

| Sample | ink original | Covers |
|---|---|---|
| [00_showcase.krt](00_showcase.krt) | none | one short scene with every construct tree-sitter-kreate highlights |
| [01_last_ferry.krt](01_last_ferry.krt) | [01_last_ferry.ink](../design/01_last_ferry.ink) | text, tags, glue, options and their lifetimes, `ask`, histories, inline variations |
| [02_market_days.krt](02_market_days.krt) | [02_market_days.ink](../design/02_market_days.ink) | variables and constants, arithmetic, effects, functions, routines |
| [03_lighthouse_night.krt](03_lighthouse_night.krt) | [03_lighthouse_night.ink](../design/03_lighthouse_night.ink) | enums and item sets, set operations, the `@` built-ins over items |
| [story/](story/) | [04_lantern_fair.ink](../design/04_lantern_fair.ink) | a story in three levels (harbour, market, fair): characters, props, game events, barks |

`story/` is a story folder: [story.krt](story/story.krt) is the root, each subfolder a level,
with its translation lock file ([l10n/lines.lock](story/l10n/lines.lock)) and a story test
([tests/lantern_fair.krtest](story/tests/lantern_fair.krtest)).

[samples.zig](samples.zig) embeds every `.krt` file here, for the tools that check them:
tree-sitter-kreate's tests and its dvui editor's sample list. A new sample goes into that
list too; `mise run parse-samples` in tree-sitter-kreate fails when one is missing.
