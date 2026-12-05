# Round 3 drafts: brief

Round 3 explored eleven topics on the card design one by one
([round3/](../round3/), report [report-round3.html](../report-round3.html)). Each topic has
several options. Reviewing eleven separate recommendations is hard, because each looks fine
alone and the trade-offs only show when they are combined. So this round builds three whole
drafts of the language. Each picks one option per topic around a single focus, so the
upsides and downsides of each option show in a full, consistent language.

| Draft | Focus | Question it answers |
|---|---|---|
| **lean** | Fewest changes to cards.md, fewest keywords and rules | How far does the current design go if we only fix the traps? |
| **screenplay** | Many small dialogs between characters; reads like a script | What does it feel like when writing conversations is the first priority? |
| **explicit** | Everything visible on the line, Zig-strict, best for tools and translation offices | What does it cost when nothing is implied? |

## Inputs (read these first)

- [goals.md](../../../goals.md): the rules every draft must keep, or name the exact change it
  needs.
- [cards.md](../../cards.md): the current reference design. A draft is a delta against it.
- The ink originals [01](../../01_last_ferry.ink), [02](../../02_market_days.ink),
  [03](../../03_lighthouse_night.ink) and their current card translations in
  [e-cards/](../e-cards/) (`.kr`; cards.md is the authority where they differ).
- For each topic, `round3/<topic>/NOTES.md` and `summary.json`: the options, their exact
  rules and examples. Read the NOTES section of every option your draft takes.

## Assignment (one option per topic)

| Topic (`round3/` folder) | lean | screenplay | explicit |
|---|---|---|---|
| dialogs: speakers | tag convention `# speaker: mara` (status quo) | speaker head `mara: (stern) \| text`, `character` declarations | speaker head `mara: (stern) \| text`, `character` declarations |
| dialogs: files | a folder is a story, subfolders are namespaces | a folder is a story, a folder per level, an area per character | Zig-style `import`, a file is a namespace |
| dialogs: ending | `finish` ends the run, the story idles | same | same |
| i18n | A line catalog, minimal kit (generated IDs, PO, `{plural n: …}`) | B mirror scripts as the translator's file (PO/XLIFF only as an export) | A line catalog with the full kit (`///` notes, text only in text lines, XLIFF/CSV exports) plus B's mirror as a read-only preview |
| decl-vs-effect | A status quo, plus `+`/`-` take one term | D starting values `coins: 20` | B `quality coins = 20` keyword |
| counts-vs-qualities | D `x.times` / `x.ago`, a bare name is never a value | C a bare name is yes/no, `x.times` the count | E `@times(x)`, `@ago(x)` |
| then-jump | B forward-only `then` | D `ask C` with gather | C inline `ask … end ask` block |
| again-default | A status quo (once unless `again`) | E shape decides, `once` replaces `arrival` | F two card words `card` / `menu`, compiler-checked |
| reserved-words | 1 status quo (fix §17, better error) | 7 dot names | 7 dot names plus 8 `@` built-ins |
| ago-semantics | A plus C (self-timing is a compile error) | B plus C (areas count too) | B plus C, written with `@` |
| one-row-branches | A house techniques (formulas, effects at the destination) | B `also:` lines | C `when … end when` block |
| side-card-order | B one order, side parts after the card's own | C `with` line at the card | D `with` list on the area header |
| inline-choices | 1 status quo, plus `\/` allowed anywhere | 2 slash tidied (spacing rule, `once`, nesting up to 3) | 5 brace chains `{if c: a}{else: b}` |

If two of your options clash, or one breaks a goals.md rule, resolve it inside your draft's
focus, say how in DRAFT.md, and record it under "deviations" in summary.json. Don't silently
pick a different option.

## Deliverables

Write into `design/explorations/round3-drafts/<draft>/`, nothing else:

1. `DRAFT.md`, at most ~350 lines:
   - the focus in two sentences;
   - every change against cards.md, as exact rules (grammar lines where syntax changes),
     grouped by topic, in the order of the table above;
   - how the combined options interact (conflicts, resolutions);
   - keyword list: total count, added, removed;
   - the exact goals.md changes the draft needs (section, old → new), or "none";
   - honest upsides and downsides of the whole draft;
   - what you are unsure of.
2. `01_last_ferry.krt`, `02_market_days.krt`, `03_lighthouse_night.krt`: the three samples
   in your draft, behaviour unchanged from the ink originals (note any deliberate fix, such
   as 02's dead `haggled > 1` branch, in a comment).
3. `showcase/`: the showcase scene below, laid out as your file model says (one or more
   `.krt` files), plus its German translation in your i18n format (e.g. `de.po`, or a mirror
   `.de.krt`, or an XLIFF excerpt), so a reader sees exactly what a translation office gets.
4. `summary.json`, valid JSON, this shape:

```json
{
  "slug": "lean",
  "name": "Lean",
  "pitch": "two sentences",
  "focus": "one sentence",
  "keywords": {"count": 31, "added": [], "removed": []},
  "choices": [
    {"topic": "dialogs", "option": "short option name", "how": "one sentence: what it looks like here",
     "upside": "one sentence, specific to this draft", "downside": "one sentence, specific to this draft"}
  ],
  "deviations": ["…"],
  "goals_changes": [{"section": "§3.6", "change": "one sentence"}],
  "pros": ["3 to 5 sentences"],
  "cons": ["3 to 5 sentences"],
  "showcase_main": "showcase/<the file a reviewer should read first>",
  "showcase_translation": "showcase/<the German file>",
  "unsure": ["…"]
}
```

`choices` has exactly one entry per topic, using these topic keys in this order:
`dialogs`, `i18n`, `decl-vs-effect`, `counts-vs-qualities`, `then-jump`, `again-default`,
`reserved-words`, `ago-semantics`, `one-row-branches`, `side-card-order`, `inline-choices`.
The upside and downside must be about this option in this draft (what it does to the
showcase or the samples), not a copy of the round-3 summary.

## The showcase scene

Same content in all three drafts, so a reviewer compares form only. Keep every line of text
exactly as given.

Level `harbour`. Characters: Mara (on screen "Captain Mara", the ferry captain) and Pip (on
screen "Pip", a kid). State: `coins` (whole, starts 7), Mara's `trust` (whole, starts 0, kept
across conversations), `ticket` (yes/no, starts no).

The game starts the conversation with Mara each time the player clicks her; it can happen
many times. One conversation:

1. Greeting, at the start of each conversation:
   - first conversation ever: Mara (stern): "You're late."
   - second or third: Mara: "Back again?"
   - fourth and later: Mara (tired): "You again. Every day, you."
2. Narration: "You count your purse: {coins} coin." / "… {coins} coins." (correct plural).
3. From the second conversation on, Pip is at the dock and joins the menu:
   - narration after the purse line: "Pip is fishing off the pier."
   - option "Wave at Pip" (stays): Pip (cheerful) says "Hiya!", next time "Hiya again!",
     from then on "…" (a stopping variation).
4. The menu, offered again after every pick until the player leaves:
   - "Ask about the ferry" (once): Mara: "Leaves at dusk." Then a nested question:
     - "Can I come along?": Mara (warm): "If you pay." Trust + 1.
     - "Never mind.": nothing else.
     - after either: Mara: "Think on it." Then back to the menu.
   - "Pay the fare" (only while coins ≥ 5 and no ticket): coins − 5, ticket = yes, Mara:
     "Aboard, then." Translator note on that line: "Nautical and curt; Mara is not friendly
     yet." Then, only if trust ≥ 1, two rows under one condition: Mara (warm): "Glad it's
     you." and trust + 1.
   - "Show the gull feather" (once in the whole story, only if trust ≥ 2): Mara: "My
     brother's. Keep it."
   - "Leave" (stays): if more than 2 picks were made in this conversation, Mara: "Finally.";
     otherwise Mara: "Already?". The conversation ends, the game goes on, all state is kept.

It exercises speakers and cues, a three-way visit variation, a plural, a side character, a
nested question with a gather, a guarded two-row branch, a once-in-the-story option, timing
within one conversation, a translator note and ending a conversation without ending the story.

## Rules for the work

- Don't edit anything outside your draft folder. Never edit goals.md or cards.md.
- Lines in `.krt` and `.md` files at most 100 columns.
- No parser exists. Check your own work by re-reading each translation against the ink
  original and the showcase spec; say in DRAFT.md that this is the only check.
- Write plainly: short sentences, no filler. The reader is the maintainer, who has to choose.
