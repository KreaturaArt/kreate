# Round 6 brief: a full review of Screenplay+ Stage

Made on 2026-12-06. The maintainer wants a thorough review of the current design: where can
keywords go, where can concepts collapse into fewer, and how can the design improve overall.

## The four criteria (every reviewer uses all four)

1. **Writer ergonomics:** how much a writer types, remembers and gets wrong while writing
   dialog. Writers are not programmers.
2. **Readability:** a script reads like a screenplay a writer, an editor or a voice director
   can follow without knowing the language.
3. **Locality of behavior:** what a line does is visible at that line or its block. Hidden
   defaults, rules that live elsewhere and action at a distance count against a design.
4. **Ease to learn and understand:** few concepts, each with one meaning, learnable from
   examples; a small first step and no cliff after it.

Keyword count is a means, not the goal. A keyword that removes a hidden rule can be worth it;
a sigil or a magic name that replaces a keyword can be worse.

## The design under review

Read in this order:

1. [round5/DRAFT.md](../round5/DRAFT.md): Screenplay+ Stage, the combined design (40
   keywords). Its story: [story/story.krt](../round5/story/story.krt),
   [story/market/market.krt](../round5/story/market/market.krt),
   [story/harbour/](../round5/story/harbour/); the same market as a file per character in
   [story-alt/market/](../round5/story-alt/market/).
2. [round3-drafts/screenplay-plus/DRAFT.md](../round3-drafts/screenplay-plus/DRAFT.md): the
   base it extends (36 keywords, the shape rule, counts, `ask`, `with`, `also:`, inline
   forms, i18n). Samples `01_last_ferry.krt`, `02_market_days.krt`, `03_lighthouse_night.krt`.
3. [goals.md](../../../goals.md): the language rules (line-independent modal lexing,
   sigil-prefixed lines, explicit nesting, backtrack-free LL(k ≤ 3), follow Zig's choices,
   keywords reserved everywhere). Proposals keep these rules or name the exact goals.md
   change (section, old → new). Never edit goals.md.
4. [cards.md](../../cards.md) (1207 lines): the reference semantics Screenplay+ revises
   (areas as piles of cards, qualities, `then`/`followup`, side cards, the step rules in §8).
   Read the parts you need.

Earlier rounds, only if useful: [report-round4.html](../report-round4.html) and
[round4/compare/COMPARISON.md](../round4/compare/COMPARISON.md) (cards vs Screenplay+).

## Deliverables (in `round6-review/<your-lens>/`)

1. `REVIEW.md`, at most ~300 lines: your lens in two sentences, then findings ranked by
   value. Every proposal shows **before** and **after** as real `.krt` lines taken from the
   story or samples, says what it saves (keywords, concepts, rules, lines typed), what it
   costs, and whether it changes goals.md.
2. `findings.json`, valid JSON:

```json
{
  "lens": "keywords | concepts | writer | locality | prior-art | minimal",
  "verdict": "two or three sentences on the design through this lens",
  "proposals": [
    {
      "id": "short-kebab-id",
      "title": "one line",
      "kind": "remove-keyword | collapse | rename | restructure | clarify | add",
      "before": ".krt lines",
      "after": ".krt lines",
      "removes": {"keywords": [], "concepts": [], "rules": []},
      "adds": {"keywords": [], "concepts": [], "rules": []},
      "scores": {"ergonomics": "+ | 0 | -", "readability": "+ | 0 | -",
                 "locality": "+ | 0 | -", "learnability": "+ | 0 | -"},
      "confidence": "high | medium | low",
      "risk": "one sentence: what could go wrong",
      "goals_change": "none, or section: old → new"
    }
  ],
  "keep": [{"what": "…", "why": "a strength to protect"}],
  "questions": ["decisions only the maintainer can make"]
}
```

## Rules

- Write only into your own `round6-review/<lens>/` folder. Never edit goals.md, cards.md,
  the drafts, round 4 or round 5. Don't commit.
- Code lines in `.krt` and `.md` at most 100 columns (text lines are exempt, as in
  Screenplay+).
- No parser exists: say the work is checked by reading only.
- Be concrete and adversarial: name the line, the rule, the misread. No praise padding; a
  short `keep` list is enough.
- Plain, short sentences. The reader is the maintainer, who has to choose.
