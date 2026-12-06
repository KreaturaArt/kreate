# Round 8 brief: every sample in the final design

> On 2026-12-06 the rewritten samples (`samples/`) and the story (`story/`) moved to
> [samples/](../../../samples/) at the repository root, where every tool reads them.

Made on 2026-12-06. The maintainer settled the final design:
[DESIGN.md](DESIGN.md) (33 keywords, §8 has the 13 answers). Before it becomes the reference
spec, every sample is rewritten in it, and the lantern fair also in today's cards.md design,
so a report can show each sample as ink, cards and final side by side.

## Inputs

- [DESIGN.md](DESIGN.md): the rules. Read it first and fully. It changes Screenplay+ Stage;
  whatever it doesn't change holds as in [round5/DRAFT.md](../round5/DRAFT.md) and
  [round3-drafts/screenplay-plus/DRAFT.md](../round3-drafts/screenplay-plus/DRAFT.md), and
  what those don't change holds as in [cards.md](../../cards.md).
- [goals.md](../../../goals.md): the language rules.
- The closest existing versions to start from:
  - prose samples: `round3-drafts/screenplay-plus/01_last_ferry.krt`, `02_market_days.krt`,
    `03_lighthouse_night.krt` (ink originals: `design/01_…ink` to `03_…ink`);
  - the showcase story: `round5/story/` (story.krt, harbour/, market/, l10n/lines.lock);
  - the lantern fair: `round7-lantern-fair/revised/story/` (ink original:
    `design/04_lantern_fair.ink`, playthrough `design/04_lantern_fair.actions`).

## Jobs (one agent each)

| Job | Output |
|---|---|
| `prose-a` | `samples/01_last_ferry.krt`, `samples/02_market_days.krt` |
| `prose-b` | `samples/03_lighthouse_night.krt` |
| `story` | `story/`: one story with three levels. `story.krt` (root), `harbour/`, `market/` (from round 5) and `fair/fair.krt` (from round 7 revised). Pip and Wren are the real round-5 characters, so the fair's `on talk(pip)` and `on talk(wren)` are true per-level answers (Q5). Update `l10n/lines.lock` only if you change round 5's excerpt. |
| `cards-fair` | `cards/04_lantern_fair.krt`: the lantern fair in **cards.md as it stands** (not the final design), in the style of `explorations/e-cards/*.kr`; cards.md has no Godot events, so model each event as an area the host starts, as the ink does with knots. |

## What every job delivers

1. The files above, with a header comment like the existing samples (what the sample covers).
   Keep the text and the player-visible behaviour of the starting version; where the final
   design changes behaviour, keep the new behaviour and list it.
2. `notes/<job>.md`, at most ~120 lines:
   - differences from the starting version, grouped (mechanical renames like `x.times` →
     `@times(x)`, then real changes);
   - **design gaps:** every place DESIGN.md didn't say what to write, what you chose, and
     why. These feed the reference spec, so be exact (rule, line, your choice);
   - places where the final design reads worse than the starting version, honestly.
3. Nothing else. Write only `samples/`, `story/`, `cards/` and `notes/` files of your job in
   `round8-final/`. Never edit DESIGN.md, goals.md, cards.md or earlier rounds. Don't commit.

## Rules

- Code lines at most 100 columns; text lines are exempt (cards-fair: follow cards.md's rule).
- No parser exists: say the work is checked by reading only.
- Plain, short sentences.
