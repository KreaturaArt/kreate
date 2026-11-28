# Syntax explorations

Three deliberately different answers to goals.md's open questions (namespaces, sigils, which
ink features to keep), made on 2026-11-28. Each design was written by a separate subagent
from the same brief: satisfy [goals.md](../../goals.md), avoid
[ink's shortcomings](../ink-shortcomings.md), and translate the three
[design samples](../README.md) while keeping their behaviour.

**Outcome:** direction C was chosen, because its syntax reads the cleanest. It is spelled out
in [../storylets.md](../storylets.md). A and B are kept for reference.

| Direction | Idea | Spec |
|---|---|---|
| A · Script | ink as a marked-up manuscript: a one- or two-character sigil column on every line, `\|` prose, a `;` line closing every block, ink's features kept nearly 1:1, one namespace with kind-marking reference sigils | [a-script/SPEC.md](a-script/SPEC.md) |
| B · Code | Dialogue as a Zig program: scenes are procedures, menus are statements, prose is a `\\` line token, braces and `;`, separate namespaces per declaration kind | [b-code/SPEC.md](b-code/SPEC.md) |
| C · Storylets (chosen) | No diverts: state plus guarded storylets (beats and choices in decks), `header:` … `end` blocks, `\|` prose, one tree of dotted paths | [c-storylets/SPEC.md](c-storylets/SPEC.md) |

Each directory holds:

- `SPEC.md`: philosophy, sigils, answers to the open questions, ink feature mapping, grammar,
  lookahead argument, trade-offs;
- `summary.json`: a summary for the report;
- `01_last_ferry.kr`, `02_market_days.kr`, `03_lighthouse_night.kr`: the samples, translated.

There is no compiler for any of them. Each designer checked their own work by re-reading the
translations against the ink originals; C also ran a throwaway parser over its grammar.
Treat their claims of meeting goals.md as unverified.

## Report

[report.html](report.html) compares the designs: overview cards, the open questions side by
side, file sizes, and every story in ink, A, B and C next to each other. Open it in a
browser. To rebuild it after changing a design, run this from the repo root:

```sh
python3 -I design/explorations/build_report.py "$PWD"
```

The script also takes `--t3 <out.html>` to write a variant for an embedded viewer that
supplies its own theme.
