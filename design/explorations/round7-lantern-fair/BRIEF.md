# Round 7 brief: the lantern fair in Stage, and in Stage with the round-6 changes

Made on 2026-12-06. [04_lantern_fair.ink](../../04_lantern_fair.ink) is a new reference
sample: a game-driven level written to stress 18 weak spots (S1-S18, listed in its header
and marked `// S<n>` in its text). Its playthrough is
[04_lantern_fair.actions](../../04_lantern_fair.actions). The round-6 review
([round6-review/REVIEW.md](../round6-review/REVIEW.md)) proposed changes to Screenplay+
Stage. This round measures them: the same level is written twice, and every weak spot is
scored in both.

## Two rewrites (one agent each)

| Folder | Rules |
|---|---|
| `stage/` | Screenplay+ Stage exactly as [round5/DRAFT.md](../round5/DRAFT.md) and [round3-drafts/screenplay-plus/DRAFT.md](../round3-drafts/screenplay-plus/DRAFT.md) define it. No improvements: where the design is awkward, write the awkward form and say so. |
| `revised/` | Stage plus the round-6 **adopt** list A1-A10 and the **recommended** option of each decision D1-D5 (D1 (b) once per visit, D2 free cues, D3 `or` in `on` lists, D4 keep `actor`, D5 end quietly). D6-D8 have no recommendation: use `event` for the fireworks (keep D6's keyword), keep `area`, and for D8 write inline effects as `{@pause(0.5)}` and `{@em: …}` and mark this as a proposal. Where the review leaves a detail open, choose, and list the choice in NOTES.md. |

Both write the root file and the fair level in the recommended round-5 layout:
`story/story.krt` (root: `coins`, the kinds, the cross-level names the fair reads; declare
Pip and Wren minimally, or reference round 5's `harbour.pip` and `market.wren` and say so)
and `story/fair/fair.krt`. Keep the ink text and the player-visible behavior; list every
difference. The ink's host-sim parts (one knot per event) become the design's own event
dispatch (`on` lines); `give_item` / `take_item` become host routines.

## Deliverables (in `round7-lantern-fair/<folder>/`)

1. `story/` as above.
2. `NOTES.md`, at most ~200 lines: rules used, choices made, differences from the ink, and
   for each S1-S18 a short paragraph: how it is written, what the writer must know that the
   line doesn't show, what was awkward.
3. `scores.json`, valid JSON:

```json
{
  "rules": "stage | revised",
  "lines": {"fair_krt": 0, "story_krt": 0, "code_lines_without_text": 0},
  "keywords_used": ["…"],
  "spots": [
    {
      "id": "S1",
      "verdict": "clean | awkward | workaround | impossible",
      "lines": "the .krt lines that implement it, verbatim, at most ~12",
      "hidden_rules": ["rules a reader needs that the lines don't show"],
      "note": "one or two sentences"
    }
  ],
  "differences_from_ink": ["…"],
  "open": ["questions for the maintainer"]
}
```

## Rules

- Write only into your own folder. Never edit goals.md, cards.md, the samples, earlier
  rounds or the other folder. Don't commit.
- Code lines at most 100 columns; text lines are exempt, as in Screenplay+.
- No parser exists: say the work is checked by reading only. Walk the actions file by hand
  against your rewrite and say where it would play differently.
- Score honestly. `revised/` is not meant to win; if a change makes a spot worse, say so.
- Plain, short sentences. The reader is the maintainer.
