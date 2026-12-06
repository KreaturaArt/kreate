"""Build report-final.html: every sample as ink, cards.md and the final design (round 8).

    python3 -I design/explorations/build_report_final.py "$PWD"
"""

import html
import json
import os
import re
import sys

ROOT = sys.argv[1]
DESIGN = os.path.join(ROOT, "design")
EXPLORE = os.path.join(DESIGN, "explorations")
FINAL = os.path.join(EXPLORE, "round8-final")

# Each sample: (id, title, kind, [(column label, [paths relative to design/])]).
SAMPLES = [
    ("s01", "01 Last ferry", "Linear conversation", [
        ("ink", ["01_last_ferry.ink"]),
        ("cards.md", ["explorations/e-cards/01_last_ferry.kr"]),
        ("final", ["explorations/round8-final/samples/01_last_ferry.krt"])]),
    ("s02", "02 Market days", "Numeric game loop", [
        ("ink", ["02_market_days.ink"]),
        ("cards.md", ["explorations/e-cards/02_market_days.kr"]),
        ("final", ["explorations/round8-final/samples/02_market_days.krt"])]),
    ("s03", "03 Lighthouse night", "World simulation", [
        ("ink", ["03_lighthouse_night.ink"]),
        ("cards.md", ["explorations/e-cards/03_lighthouse_night.kr"]),
        ("final", ["explorations/round8-final/samples/03_lighthouse_night.krt"])]),
    ("s04", "04 Lantern fair", "Game-driven level", [
        ("ink", ["04_lantern_fair.ink"]),
        ("cards.md", ["explorations/round8-final/cards/04_lantern_fair.krt"]),
        ("final", ["explorations/round8-final/story/fair/fair.krt"])]),
    ("sh", "Harbour level", "Showcase, no ink", [
        ("cards.md", ["explorations/round4/compare/cards/harbour.krt"]),
        ("final", ["explorations/round8-final/story/story.krt",
                   "explorations/round8-final/story/harbour/harbour.krt",
                   "explorations/round8-final/story/harbour/pip.krt"])]),
    ("sm", "Market level", "Showcase, no ink", [
        ("cards.md", ["explorations/round4/compare/cards/market.krt"]),
        ("final", ["explorations/round8-final/story/market/market.krt"])]),
]

KEYWORDS = set("""area card end do say with needs wants ask quality const var function extern
enum character actor formula routine host kind on bark once again side if else also go finish
and or not has lacks yes no followup fixed mod plural stopping cycle shuffle event then
arrival""".split())

FINAL_KEYWORDS = set("""area card end do say with needs wants ask const var function routine
extern enum character actor on bark once again side if else also go finish and or not has lacks
yes no""".split())


def read(rel):
    with open(os.path.join(DESIGN, rel), encoding="utf-8") as f:
        return f.read()


def load(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


GAPS = load(os.path.join(FINAL, "gaps.json"))


def esc(text):
    return html.escape(text, quote=False)


def inline(text):
    out = []
    for part in re.split(r"(`[^`]+`)", text):
        if len(part) > 1 and part.startswith("`") and part.endswith("`"):
            out.append("<code>" + esc(part[1:-1]) + "</code>")
        else:
            out.append(esc(part))
    return "".join(out)


def is_comment(line, ink):
    s = line.strip()
    return s.startswith("//") or (ink and (s.startswith("/*") or s.startswith("*/")))


def code_lines(text, ink):
    count = 0
    in_block = False
    for line in text.splitlines():
        s = line.strip()
        if ink and s.startswith("/*"):
            in_block = True
        if in_block:
            in_block = "*/" not in s
            continue
        if s and not is_comment(line, ink):
            count += 1
    return count


def hl_krt(line):
    if line.strip().startswith("//"):
        return f'<span class="c">{esc(line)}</span>'
    code, comment = line, ""
    match = re.search(r"\s//\s", line)
    if match and "|" not in line[:match.start()]:
        code, comment = line[:match.start()], line[match.start():]
    split = re.search(r"(^|\s)([|?])(\s|$)", code)
    head, text = (code[:split.start(2)], code[split.start(2):]) if split else (code, "")
    words = re.split(r"([A-Za-z_][A-Za-z0-9_]*|@[a-z_]+)", head)
    out = []
    for word in words:
        if word in KEYWORDS:
            out.append(f'<b class="k">{esc(word)}</b>')
        elif word.startswith("@"):
            out.append(f'<span class="b">{esc(word)}</span>')
        else:
            out.append(esc(word))
    out.append(f'<span class="t">{esc(text)}</span>' if text else "")
    out.append(f'<span class="c">{esc(comment)}</span>' if comment else "")
    return "".join(out)


def hl_ink(line, state):
    s = line.strip()
    if state["block"] or s.startswith("/*"):
        state["block"] = "*/" not in s
        return f'<span class="c">{esc(line)}</span>'
    if s.startswith("//"):
        return f'<span class="c">{esc(line)}</span>'
    if s.startswith("==="):
        return f'<b class="k">{esc(line)}</b>'
    if s.startswith("=") or s.startswith("~") or s.startswith("VAR") or s.startswith("LIST") \
            or s.startswith("CONST") or s.startswith("EXTERNAL"):
        return f'<span class="b">{esc(line)}</span>'
    match = re.match(r"(\s*(?:[*+-]\s*)+)(.*)", line)
    if match and s[:1] in "*+-":
        return f'<b class="k">{esc(match.group(1))}</b><span class="t">{esc(match.group(2))}</span>'
    return f'<span class="t">{esc(line)}</span>'


def h_code(rel):
    text = read(rel)
    ink = rel.endswith(".ink")
    state = {"block": False}
    rows = []
    for number, line in enumerate(text.splitlines(), 1):
        body = hl_ink(line, state) if ink else hl_krt(line)
        rows.append(f'<span class="n">{number}</span>{body}')
    name = os.path.basename(rel)
    return f'<div class="file">{esc(name)}</div><pre>' + "\n".join(rows) + "</pre>"


def column_stats(paths):
    total = code = 0
    words = 0
    for rel in paths:
        text = read(rel)
        total += len(text.splitlines())
        code += code_lines(text, rel.endswith(".ink"))
        if not rel.endswith(".ink"):
            for line in text.splitlines():
                head = re.split(r"(^|\s)[|?](\s|$)|//", line)[0]
                words += sum(1 for w in re.findall(r"[a-z_]+", head) if w in KEYWORDS)
    return total, code, words


def h_sample(sample):
    sid, title, kind, columns = sample
    stats = []
    cols = []
    for label, paths in columns:
        total, code, words = column_stats(paths)
        kw = "" if label == "ink" else f", {words} keyword uses"
        stats.append(f"<li><b>{esc(label)}</b>: {total} lines, {code} code{kw}</li>")
        cols.append(f'<div class="col"><div class="lbl">{esc(label)}</div>'
                    + "".join(h_code(rel) for rel in paths) + "</div>")
    grid = f'<div class="grid g{len(cols)}">' + "".join(cols) + "</div>"
    return (f'<section class="sample" id="{sid}"><h2>{esc(title)} <span class="kind">'
            f'{esc(kind)}</span></h2><ul class="stats">{"".join(stats)}</ul>{grid}</section>')


SPOTS = [
    ("S1", "three option lifetimes + an exit that never vanishes", "awkward", "awkward",
     "clean", "once per visit is the default (Q1)"),
    ("S2", "menu loop without the greeting; second-visit greeting", "clean", "clean", "clean",
     ""),
    ("S3", "a question nested three deep, in place", "awkward", "awkward", "clean",
     "`ask … end ask`"),
    ("S4", "one question asked from two places", "workaround", "workaround", "workaround",
     "written twice, by decision (Q3)"),
    ("S5", "conversations that end vs cut short", "awkward", "awkward", "clean",
     "`finish` only cuts short"),
    ("S6", "the game picks a conversation by priority", "clean", "clean", "clean",
     "`or` in `on` lines"),
    ("S7", "an argument, a third interrupts, one continuation", "clean", "workaround",
     "clean", ""),
    ("S8", "barks while a conversation waits", "workaround", "awkward", "clean",
     "`area x bark`"),
    ("S9", "a per-visit count read outside the visit", "clean", "clean", "clean",
     "`@this_visit(x)` anchored to x's area"),
    ("S10", "cross-level characters and state", "workaround", "workaround", "workaround",
     "per-level `on talk(harbour.pip)` (Q5); Y1 open"),
    ("S11", "props that answer events", "clean", "clean", "clean", ""),
    ("S12", "a level's own items; bought vs has", "clean", "workaround", "clean", ""),
    ("S13", "an option shown but not affordable", "awkward", "workaround", "awkward",
     "`wants` + `else:` (Q4): Fenn's reply is back"),
    ("S14", "cues and in-line effects", "workaround", "workaround", "clean",
     "free cues (Q7), `{@pause}` `{@em}` (Q9)"),
    ("S15", "a level event mid-conversation", "workaround", "awkward", "awkward",
     "a bark answered by `happen` (Q2, Q6)"),
    ("S16", "nothing left to ask; an event with nothing to say", "clean", "clean", "clean",
     ""),
    ("S17", "plurals, sentences from parts", "awkward", "awkward", "clean",
     "`{@plural(n): …}`, whole sentences"),
    ("S18", "a place that is also a conversation", "workaround", "clean", "clean", ""),
]


def badge(verdict):
    return f'<span class="v v-{esc(verdict)}">{esc(verdict)}</span>'


def h_spots():
    rows = "".join(
        f"<tr><td>{sid}</td><td>{inline(what)}</td><td>{badge(c)}</td><td>{badge(s)}</td>"
        f"<td>{badge(r)}</td><td>{inline(final)}</td></tr>"
        for sid, what, c, s, r, final in SPOTS)
    return ('<div class="tw"><table><tr><th></th><th>Weak spot (04)</th><th>cards.md</th>'
            '<th>Stage</th><th>Round 7 revised</th><th>Final design</th></tr>'
            + rows + "</table></div>")


def h_gaps():
    spec = "".join(f"<tr><td>{g['id']}</td><td>{inline(g['gap'])}</td>"
                   f"<td>{inline(g['choice'])}</td><td>{esc(g['from'])}</td></tr>"
                   for g in GAPS["spec"])
    you = "".join(f'<section class="card"><h3><span class="id">{g["id"]}</span>'
                  f'{inline(g["gap"])}</h3><p>{inline(g["why"])}</p><p><b>Recommended:</b> '
                  f'{inline(g["recommend"])}</p></section>' for g in GAPS["you"])
    return (f"<h3>For you to decide before the spec</h3>{you}"
            "<h3>For the spec to state (the rewrites' choices)</h3>"
            '<div class="tw"><table><tr><th></th><th>Gap</th><th>Choice</th><th>Found by</th>'
            f"</tr>{spec}</table></div>")


CSS = """
:root{--bg:#fbfaf7;--fg:#1d1d1b;--mute:#6a675f;--line:#e2ded4;--card:#fff;
--acc:#2f6f5e;--accbg:#e6f1ec;--code:#f5f3ee;--warn:#8a5a14;--warnbg:#f7ecd9;
--bad:#9b3b2e;--badbg:#f6e1dc;--kw:#7a3e9d;--bi:#1f6a8a;--txt:#3b3a36;--com:#9a968c}
@media (prefers-color-scheme:dark){:root:not([data-theme="light"]){--bg:#171716;
--fg:#e9e6df;--mute:#a19d93;--line:#34322e;--card:#1f1f1d;--acc:#7cc7ae;--accbg:#1d2e28;
--code:#1e1e1c;--warn:#e0b065;--warnbg:#33291a;--bad:#e8907f;--badbg:#3a221d;--kw:#c99be6;
--bi:#7cc3e0;--txt:#dcd8cf;--com:#78756d}}
:root[data-theme="dark"]{--bg:#171716;--fg:#e9e6df;--mute:#a19d93;--line:#34322e;
--card:#1f1f1d;--acc:#7cc7ae;--accbg:#1d2e28;--code:#1e1e1c;--warn:#e0b065;--warnbg:#33291a;
--bad:#e8907f;--badbg:#3a221d;--kw:#c99be6;--bi:#7cc3e0;--txt:#dcd8cf;--com:#78756d}
*{box-sizing:border-box}
body{margin:0;background:var(--bg);color:var(--fg);
font:16px/1.55 ui-sans-serif,system-ui,-apple-system,"Segoe UI",sans-serif}
main{max-width:1560px;margin:0 auto;padding:32px 16px 80px}
.narrow{max-width:1040px}
h1{font-size:1.9rem;margin:0 0 .4rem}
h2{margin:2.4rem 0 .6rem;font-size:1.35rem;border-bottom:1px solid var(--line);
padding-bottom:.3rem}
h3{font-size:1.05rem;margin:1.2rem 0 .5rem;display:flex;gap:.6rem;align-items:baseline}
.kind{font-size:.85rem;color:var(--mute);font-weight:400}
.lead{color:var(--mute)}
nav{display:flex;flex-wrap:wrap;gap:6px;margin:1rem 0}
nav a{font-size:.85rem;border:1px solid var(--line);border-radius:14px;padding:2px 10px;
color:var(--fg);text-decoration:none}
code{font:.88em ui-monospace,SFMono-Regular,Menlo,monospace;background:var(--code);
padding:0 4px;border-radius:3px}
.grid{display:grid;gap:10px}.g3{grid-template-columns:repeat(3,minmax(0,1fr))}
.g2{grid-template-columns:repeat(2,minmax(0,1fr))}
@media (max-width:900px){.g3,.g2{grid-template-columns:1fr}}
.col{min-width:0}
.lbl{font-size:.75rem;color:var(--mute);text-transform:uppercase;letter-spacing:.05em;
margin:.2rem 0}
.file{font:600 .78rem ui-monospace,monospace;color:var(--mute);margin:.6rem 0 .2rem}
pre{font:11.5px/1.5 ui-monospace,SFMono-Regular,Menlo,monospace;background:var(--code);
border:1px solid var(--line);padding:8px 10px;border-radius:6px;overflow:auto;margin:0;
max-height:760px;color:var(--txt)}
pre .n{display:inline-block;width:2.6em;color:var(--com);user-select:none}
pre .c{color:var(--com)}pre .k{color:var(--kw)}pre .b{color:var(--bi)}
ul.stats{display:flex;flex-wrap:wrap;gap:4px 18px;list-style:none;padding:0;margin:.2rem 0
.6rem;font-size:.85rem;color:var(--mute)}
.tw{overflow-x:auto;margin:.6rem 0}
table{border-collapse:collapse;width:100%;font-size:.9rem}
th,td{border-bottom:1px solid var(--line);padding:6px 8px;text-align:left;vertical-align:top}
th{color:var(--mute);font-weight:600}
.v{font-size:.75rem;padding:1px 7px;border-radius:10px;white-space:nowrap}
.v-clean{color:var(--acc);background:var(--accbg)}
.v-awkward{color:var(--warn);background:var(--warnbg)}
.v-workaround,.v-impossible{color:var(--bad);background:var(--badbg)}
.card{background:var(--card);border:1px solid var(--line);border-radius:10px;
padding:12px 16px;margin:10px 0}.card h3{margin:0 0 .3rem}.card p{margin:.3rem 0}
.id{font:600 .8rem ui-monospace,monospace;color:var(--acc);background:var(--accbg);
padding:1px 7px;border-radius:4px;flex:none}
"""


def build():
    nav = "".join(f'<a href="#{s[0]}">{esc(s[1])}</a>' for s in SAMPLES)
    kw = " ".join(f"<code>{w}</code>" for w in sorted(FINAL_KEYWORDS))
    assert len(FINAL_KEYWORDS) == 34
    parts = [
        '<div class="narrow">',
        "<h1>kreate samples: ink, cards.md, final design</h1>",
        '<p class="lead">Every sample in the three versions, side by side. ink is the '
        "reference; <b>cards.md</b> is today's design document; <b>final</b> is "
        "<code>design/explorations/round8-final/DESIGN.md</code> (round 8). The harbour, "
        "market and fair are one story in the final design. Checked by reading only: no "
        "parser exists.</p>",
        f"<p><b>The final design's 34 keywords:</b> {kw}. Rare forms are <code>@</code> "
        "built-ins: variations, counts, <code>@plural</code>, <code>@pause</code>, "
        "<code>@em</code>, <code>@mod</code>.</p>",
        f"<nav>{nav}<a href='#spots'>Weak spots</a><a href='#gaps'>Gaps</a></nav>",
        "</div>",
        "".join(h_sample(s) for s in SAMPLES),
        '<div class="narrow">',
        '<h2 id="spots">The 18 weak spots of the lantern fair</h2>',
        '<p class="lead">Verdicts from the agents that wrote each version (cards.md and '
        "round 7). The final column says what changed from round 7's revised rules; the "
        "final fair was not scored again.</p>",
        h_spots(),
        '<h2 id="gaps">What the rewrites found</h2>',
        '<p class="lead">Places DESIGN.md didn\'t say what to write. Full notes: '
        "<code>round8-final/notes/</code>.</p>",
        h_gaps(),
        "</div>",
    ]
    return ("<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\">"
            "<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">"
            "<title>Samples Side by Side</title><style>" + CSS + "</style></head><body><main>"
            + "".join(parts) + "</main></body></html>\n")


def main():
    with open(os.path.join(EXPLORE, "report-final.html"), "w", encoding="utf-8") as f:
        f.write(build())


main()
