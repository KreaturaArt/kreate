# Syntax explorations

Two rounds of deliberately different designs, made on 2026-11-28. Each design was written by a
separate subagent from the same brief: satisfy [goals.md](../../goals.md), avoid
[ink's shortcomings](../ink-shortcomings.md), and translate the three
[design samples](../README.md) while keeping their behaviour.

**Outcome:** direction E was chosen and spelled out as `design/cards.md` (now in git history).
Rounds 3 to 8 refined it into the reference, [../spec.md](../spec.md). The other designs are
kept for reference.

## Round 1: answering goals.md's open questions

Three answers to the open questions (namespaces, sigils, which ink features to keep). C won,
because its syntax read the cleanest, and was spelled out in
[c-storylets/DESIGN.md](c-storylets/DESIGN.md).

| Direction | Idea | Spec |
|---|---|---|
| A · Script | ink as a marked-up manuscript: a one- or two-character sigil column on every line, `\|` prose, a `;` line closing every block, ink's features kept nearly 1:1, one namespace with kind-marking reference sigils | [a-script/SPEC.md](a-script/SPEC.md) |
| B · Code | Dialogue as a Zig program: scenes are procedures, menus are statements, prose is a `\\` line token, braces and `;`, separate namespaces per declaration kind | [b-code/SPEC.md](b-code/SPEC.md) |
| C · Storylets | No diverts: state plus guarded storylets (beats and choices in decks), `header:` … `end` blocks, `\|` prose, one tree of dotted paths | [c-storylets/SPEC.md](c-storylets/SPEC.md) |

## Round 2: storylets for writers

Three refinements of C, each trying to make syntax and semantics easy to grasp for a writer who
has never programmed, while staying structured. Each also took on C's open questions and
shortcomings (linear boilerplate, thinking in turns, echoed choice text, scene parameters,
early exit, global order, inline variation, types, reserved words, code feel, `since` being 0,
beats playing once per phase). E won.

| Direction | Idea | Spec |
|---|---|---|
| D · Plain words | A gamebook written as instructions to a stage manager: scenes you `go to`, `?` choices, short English sentences for conditions and changes | [d-plain/SPEC.md](d-plain/SPEC.md) |
| E · Cards (chosen) | Areas are piles of cards with one fixed template (header, `needs`, rows, options, `end card`); a card plays once unless `again`; qualities as state; computation lives in formulas and routines outside the cards | [e-cards/SPEC.md](e-cards/SPEC.md) |
| F · Manuscript | One Markdown-style mark per line (`#` scene, `\|` line, `?` choice, `~` logic, `->` turn the page), every part closed by a rule line | [f-manuscript/SPEC.md](f-manuscript/SPEC.md) |

## Rounds 3 to 8: from cards to the final design (2026-11-29 to 2026-12-06)

| Round | Folder | Report | What it did |
|---|---|---|---|
| 3 | [round3/](round3/), [round3-drafts/](round3-drafts/) | [report-round3.html](report-round3.html), [report-drafts.html](report-drafts.html) | 11 explorations of cards' weak spots; three drafts; Screenplay+ chosen, with a market level |
| 4 | [round4/](round4/) | [report-round4.html](report-round4.html) | cards vs Screenplay+; three ideas for linking dialog to Godot nodes |
| 5 | [round5/](round5/) | [report-round5.html](report-round5.html) | Screenplay+ Stage: actors, events, barks, the editor; file layout per level |
| 6 | [round6-review/](round6-review/) | [report-round6.html](report-round6.html) | six-lens review: keywords, concepts, writer, locality, prior art, minimal |
| 7 | [round7-lantern-fair/](round7-lantern-fair/) | [report-round7.html](report-round7.html) | sample 04 written in Stage and in Stage with the review's changes |
| 8 | [round8-final/](round8-final/) | [report-final.html](report-final.html) | the final design, every sample rewritten in it (now in [samples/](../../samples/)), the decisions behind [../spec.md](../spec.md) |

## Contents of each directory

- `SPEC.md`: philosophy, sigils, the answers to the open questions (round 1) or the addressed
  shortcomings (round 2), ink feature mapping, grammar, lookahead argument, trade-offs;
- `summary.json`: a summary for the report;
- `01_last_ferry.kr`, `02_market_days.kr`, `03_lighthouse_night.kr`: the samples, translated.

There is no compiler for any of them. Each designer checked their own work by re-reading the
translations against the ink originals; C also ran a throwaway parser over its grammar.
Treat their claims of meeting goals.md as unverified.

## Reports

- [report.html](report.html) compares round 1: overview cards, the open questions side by
  side, file sizes, and every story in ink, A, B and C next to each other.
- [report-storylets.html](report-storylets.html) compares round 2: overview cards, a
  cheatsheet per design, C's shortcomings against D, E and F, file sizes, and every story in
  ink, C, D, E and F.

Open them in a browser. To rebuild them after changing a design, run this from the repo root:

```sh
python3 -I design/explorations/build_report.py "$PWD"
python3 -I design/explorations/build_report_storylets.py "$PWD"
python3 -I design/explorations/build_report_round3.py "$PWD"
python3 -I design/explorations/build_report_drafts.py "$PWD"
python3 -I design/explorations/build_report_round4.py "$PWD"
python3 -I design/explorations/build_report_round5.py "$PWD"
python3 -I design/explorations/build_report_round6.py "$PWD"
python3 -I design/explorations/build_report_round7.py "$PWD"
python3 -I design/explorations/build_report_final.py "$PWD"
```

All but the last three also take `--t3 <out.html>` to write a variant for an embedded viewer
that supplies its own theme.
