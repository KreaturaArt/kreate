# Screenplay+ : brief for the revised screenplay draft

The maintainer liked the **screenplay** draft best and asked for a revision that mitigates its
downsides, plus a new example with a multi-character scene. Keep `screenplay/` untouched as the
original; write the revision into `round3-drafts/screenplay-plus/`. Everything in
[BRIEF.md](BRIEF.md) still holds (inputs, rules, showcase scene, summary.json shape) unless
this file says otherwise.

## Revisions to make

| # | Screenplay downside | Revision |
|---|---|---|
| 1 | Translators edit script copies; structural IDs shift on every inserted line; one changed word flags a whole card | i18n A as the source of truth: every text line gets a **generated, stable ID** kept in a template (`story.pot`) and a lock file, not derived from structure; each language is a PO catalog; XLIFF/CSV exports for offices; staleness per line. Speaker, cue, `///` note, card path and "when it shows" go into every unit. B's mirror script stays as a **read-only preview** (`kreate preview de`). Keep the kit (text only in text lines, `{plural …}`, `///`, translated tags, language files). |
| 2 | `coins: 7` vs `coins = 7` differ by one character; `:` has eight uses | Declarations take decl-vs-effect B: `quality coins = 7` at folder scope, as lines at the top of an area (replacing the header parentheses) and inside a `character` body. A name followed by `:` inside a card is then always a speaker. Also take the one-term rule: `x + v` / `x - v` take one term, `stock - price - 1` is an error. |
| 3 | Side-card text repeats on every pick | A side card's text prints the first time it joins during a visit to the joining card's area; its options join on every step. No syntax. |
| 4 | A side character's lines live in another character's file | `with` takes a path: `with pip.on_pier` (or whatever your file model makes natural). A side character's file holds all its lines. Say how lookup and `needs` evaluation work for a side card from another area, and what "per visit" means then. |
| 5 | Text lines split with glue to fit 100 columns; translators get fragments | Text lines (`\|` and `?` lines and spoken lines) are exempt from the 100-column limit; code lines keep it; editors soft-wrap. Rejoin every sentence that was split only for the limit. (This is a style/limit rule; say whether it touches goals.md.) |
| 6 | 48 words a writer can't use as names | Take reserved-words 8 as well: built-ins are written `@turns()`, `@count(s)` and reserve no names. Keep dot names. |
| 7 | Once-per-conversation needs an area flag plus `again` | Add a history member counting picks during the current visit of the option's area, e.g. `x.this_visit` (choose the best word; `x.here`, `x.now`, `x.visit` are alternatives; say why). The showcase's "Ask about the ferry" uses it instead of `asked_ferry`. |
| 8 | `ask` adds a saved reading position | Keep `ask`, make it harmless: at most 8 waiting asks, downward only (fixed size); the saved form is the asking option's path plus the ordinal of the `ask` within it, never a row index; if the option changed between save and load (a game patch), resume at the rows after that `ask`, or define the exact fallback. Give the exact rewording of cards.md §1's "nothing tracks a reading position". |
| 9 | How often a card plays is implicit in its shape | Keep again-default E. Add: tools show each card's derived kind next to its header; `again` on a card with options stays an error; the writer's guide rule "an event that must never repeat says `once`". If you see a cheap compile-time check that catches a quietly replaying one-time event, propose it. |
| 10 | Character and area names clash (`talk_mara`, `pip_on_pier`) | Optional. Propose a fix only if it is cheap and keeps one tree of names (e.g. a character's own area, or a file that is its area). Otherwise leave it and say so. |

Record for each revision: what changed, the cost (keywords, rules, goals.md lines), and
whether it fully or partly removes the downside.

## New example: the market (a multi-character scene)

Write it in `screenplay-plus/market/` as a level folder, laid out by your file model, plus its
German catalog (`de.po` excerpt or full) and the read-only German preview. You write the text
yourself; keep it short and natural, and keep the whole example around 150–220 code lines.
It must show, at least:

- **A square** the game starts when the player enters the market, with a passage once per visit
  (market noise), and a crowd line that varies (shuffle) on every return.
- **Three merchants**, each in their own file with their own area: Wren (spices), Oskar
  (fishmonger), Old Hilde (baker). Their stalls join the square's menu through `with` from
  their own files ("Go to Wren's stall", …); walking over is a `go`.
- **A real multi-character exchange**: on the first visit Wren and Oskar argue across the aisle
  (four or more alternating spoken lines with cues), Hilde comments, narration in between.
- **Cross-character state**: buying herring at Oskar's makes Wren comment on the smell at her
  stall; a shared `feud` quality between Wren and Oskar rises with such moments.
- **A group decision** once in the story when `feud` reaches a threshold: both merchants at the
  player, an `ask` with "Side with Wren" / "Side with Oskar" / "Stay out of it", Hilde
  stepping in as the gather, and the outcome remembered (a kind value) and reacted to later by
  at least one merchant.
- **Haggling** at one stall with a price formula and a plural ("{n} coin" / "{n} coins").
- **A per-character variation** (e.g. Hilde's greeting, stopping) and a **translator note**
  (e.g. Hilde speaks old-fashioned; formal "Sie" in German).
- **A once-per-conversation option** using revision 7.
- **A side character from another level**: Pip (from the harbour showcase) joins the square
  through a `with` path into the harbour folder, to show revision 4 across levels. Reuse the
  showcase's cast; the market and harbour folders are levels of one story.
- **Leaving** the market ends the run (`finish`); state is kept.

## Deliverables (in `screenplay-plus/`)

1. `DRAFT.md`, standalone (a delta against cards.md, like screenplay's), ≤ ~400 lines, with a
   section "What changed from screenplay" listing revisions 1–10 with cost and effect.
2. The three samples, updated (`@` built-ins, `quality`, rejoined sentences, …).
3. `showcase/` (the Mara scene from BRIEF.md, unchanged text) with its German catalog
   (`l10n/de.po`, plus `story.pot` and an XLIFF excerpt if useful) and the read-only preview.
4. `market/` as above.
5. `summary.json`: BRIEF.md's shape, slug `screenplay-plus`, name `Screenplay+`, plus:
   - `"revisions": [{"downside": "…", "fix": "…", "cost": "…", "effect": "removed" | "reduced" | "kept"}]`
     (one per row of the table above);
   - `"market_main"`: the market file a reviewer should read first;
   - `"market_translation"`: the German market file to show.
