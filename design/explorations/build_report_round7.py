"""Build round 7: round7-lantern-fair/COMPARISON.md and report-round7.html.

Both come from round7-lantern-fair/takeaways.json and the two scores.json files.

    python3 -I design/explorations/build_report_round7.py "$PWD"
"""

import html
import json
import os
import re
import sys

ROOT = sys.argv[1]
EXPLORE = os.path.join(ROOT, "design", "explorations")
FAIR = os.path.join(EXPLORE, "round7-lantern-fair")
VERSIONS = ["stage", "revised"]


def load(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


TAKE = load(os.path.join(FAIR, "takeaways.json"))
SCORES = {v: load(os.path.join(FAIR, v, "scores.json")) for v in VERSIONS}
SPOTS = {v: {s["id"]: s for s in SCORES[v]["spots"]} for v in VERSIONS}
SPOT_IDS = [s["id"] for s in SCORES["stage"]["spots"]]
assert SPOT_IDS == [s["id"] for s in SCORES["revised"]["spots"]]
assert len(SPOT_IDS) == 18


def spot_titles():
    """The S1-S18 titles from the ink sample's header."""
    titles = {}
    path = os.path.join(ROOT, "design", "04_lantern_fair.ink")
    with open(path, encoding="utf-8") as f:
        current = None
        for line in f:
            match = re.match(r"//\s+(S\d+)\s+(.*)", line)
            if match:
                current = match.group(1)
                titles[current] = match.group(2).strip()
            elif current and re.match(r"//\s{7}\S", line):
                titles[current] += " " + line[2:].strip()
            else:
                current = None
    assert all(s in titles for s in SPOT_IDS), titles.keys()
    return titles


TITLES = spot_titles()


# ---------------------------------------------------------------- markdown


def md_table(head, rows):
    out = ["| " + " | ".join(head) + " |", "|" + "---|" * len(head)]
    for row in rows:
        out.append("| " + " | ".join(c.replace("|", "\\|") for c in row) + " |")
    return out


def build_md():
    t = TAKE
    out = [f"# {t['title']}", "",
           "Made on 2026-12-06 ([BRIEF](BRIEF.md)). Built by `build_report_round7.py` from",
           "`takeaways.json` and the two `scores.json`; edit those, not this file.", ""]
    out += [" ".join(t["summary"]), "", "## Numbers", ""]
    out += md_table(["What", "Stage", "Revised"],
                    [[m["what"], m["stage"], m["revised"]] for m in t["metrics"]])
    out += ["", "## The 18 spots", ""]
    rows = []
    for sid in SPOT_IDS:
        a, b = SPOTS["stage"][sid], SPOTS["revised"][sid]
        rows.append([sid, TITLES[sid], a["verdict"], b["verdict"], b["note"]])
    out += md_table(["Spot", "What", "Stage", "Revised", "Revised note"], rows)
    out += ["", "## What the rewrites showed", ""] + [f"- {o}" for o in t["observations"]]
    out += ["", "## Gaps round 6 did not cover", ""]
    for g in t["gaps"]:
        out += [f"### {g['id']}. {g['title']} ({g['spot']})", "", g["problem"], ""]
        out += [f"- {o}" for o in g["options"]]
        out += ["", f"**Recommended: {g['recommend']}.** {g['why']}", ""]
    out += ["## Details the revised rewrite had to invent", ""]
    out += md_table(["Detail", "Adopt?"], [[i["what"], i["adopt"]] for i in t["invented"]])
    out += ["", "## Open questions", ""] + [f"- {q}" for q in t["open"]]
    out += ["", "## Files", "",
            "- [stage/NOTES.md](stage/NOTES.md), [stage/story/](stage/story/)",
            "- [revised/NOTES.md](revised/NOTES.md) (starts with the revised rule sheet),",
            "  [revised/story/](revised/story/)", ""]
    return "\n".join(out)


# ---------------------------------------------------------------- html


def esc(text):
    return html.escape(text, quote=False)


def inline(text):
    out = []
    for part in re.split(r"(`[^`]+`|\*\*[^*]+\*\*)", text):
        if len(part) > 1 and part.startswith("`") and part.endswith("`"):
            out.append("<code>" + esc(part[1:-1]) + "</code>")
        elif len(part) > 4 and part.startswith("**") and part.endswith("**"):
            out.append("<b>" + esc(part[2:-2]) + "</b>")
        else:
            out.append(esc(part))
    return "".join(out)


def h_table(head, rows, cls=""):
    th = "".join(f"<th>{esc(h)}</th>" for h in head)
    body = "".join("<tr>" + "".join(f"<td>{c}</td>" for c in row) + "</tr>" for row in rows)
    return f'<div class="tw"><table class="{cls}"><tr>{th}</tr>{body}</table></div>'


def badge(verdict):
    return f'<span class="v v-{esc(verdict)}">{esc(verdict)}</span>'


def h_side(spot, version):
    hidden = "".join(f"<li>{inline(h)}</li>" for h in spot["hidden_rules"])
    return (f'<div class="side"><div class="lbl">{version} {badge(spot["verdict"])}</div>'
            f'<pre>{esc(spot["lines"])}</pre><p>{inline(spot["note"])}</p>'
            f'<div class="lbl">Not on the line</div><ul class="hid">{hidden}</ul></div>')


def h_spot(sid):
    a, b = SPOTS["stage"][sid], SPOTS["revised"][sid]
    return (f'<details class="spot" id="{sid}"><summary><span class="id">{sid}</span>'
            f'{inline(TITLES[sid])} {badge(a["verdict"])} → {badge(b["verdict"])}</summary>'
            f'<div class="ba">{h_side(a, "Stage")}{h_side(b, "Revised")}</div></details>')


def h_gap(g):
    opts = "".join(f"<li>{inline(o)}</li>" for o in g["options"])
    return (f'<section class="card"><h3><span class="id">{g["id"]}</span>{inline(g["title"])}'
            f' <a href="#{g["spot"]}" class="tag">{g["spot"]}</a></h3>'
            f'<p>{inline(g["problem"])}</p><ul>{opts}</ul><p class="recline"><b>'
            f'Recommended: {inline(g["recommend"])}.</b> {inline(g["why"])}</p></section>')


CSS = """
:root{--bg:#fbfaf7;--fg:#1d1d1b;--mute:#6a675f;--line:#e2ded4;--card:#fff;
--acc:#2f6f5e;--accbg:#e6f1ec;--code:#f3f1ec;--warn:#8a5a14;--warnbg:#f7ecd9;
--bad:#9b3b2e;--badbg:#f6e1dc}
@media (prefers-color-scheme:dark){:root:not([data-theme="light"]){--bg:#171716;
--fg:#e9e6df;--mute:#a19d93;--line:#34322e;--card:#1f1f1d;--acc:#7cc7ae;
--accbg:#1d2e28;--code:#262522;--warn:#e0b065;--warnbg:#33291a;--bad:#e8907f;
--badbg:#3a221d}}
:root[data-theme="dark"]{--bg:#171716;--fg:#e9e6df;--mute:#a19d93;--line:#34322e;
--card:#1f1f1d;--acc:#7cc7ae;--accbg:#1d2e28;--code:#262522;--warn:#e0b065;
--warnbg:#33291a;--bad:#e8907f;--badbg:#3a221d}
*{box-sizing:border-box}
body{margin:0;background:var(--bg);color:var(--fg);
font:16px/1.55 ui-sans-serif,system-ui,-apple-system,"Segoe UI",sans-serif}
main{max-width:1040px;margin:0 auto;padding:32px 16px 80px}
h1{font-size:1.9rem;margin:0 0 .4rem}h2{margin:2.4rem 0 .8rem;font-size:1.35rem;
border-bottom:1px solid var(--line);padding-bottom:.3rem}
h3{font-size:1.05rem;margin:0 0 .5rem;display:flex;gap:.6rem;align-items:baseline;
flex-wrap:wrap}
.id{font:600 .8rem ui-monospace,monospace;color:var(--acc);background:var(--accbg);
padding:1px 7px;border-radius:4px;flex:none;margin-right:.4rem}
.lead{color:var(--mute)}
code{font:.88em ui-monospace,SFMono-Regular,Menlo,monospace;background:var(--code);
padding:0 4px;border-radius:3px}
pre{font:12px/1.45 ui-monospace,SFMono-Regular,Menlo,monospace;background:var(--code);
padding:10px 12px;border-radius:6px;overflow-x:auto;margin:0}
.tw{overflow-x:auto;margin:.6rem 0}
table{border-collapse:collapse;width:100%;font-size:.9rem}
th,td{border-bottom:1px solid var(--line);padding:6px 8px;text-align:left;vertical-align:top}
th{color:var(--mute);font-weight:600}
.v{font-size:.75rem;padding:1px 7px;border-radius:10px;white-space:nowrap}
.v-clean{color:var(--acc);background:var(--accbg)}
.v-awkward{color:var(--warn);background:var(--warnbg)}
.v-workaround,.v-impossible{color:var(--bad);background:var(--badbg)}
.card{background:var(--card);border:1px solid var(--line);border-radius:10px;
padding:16px 18px;margin:14px 0}
.tag{font-size:.75rem;border:1px solid var(--line);border-radius:10px;padding:0 6px;
color:var(--mute);text-decoration:none}
details.spot{border-top:1px solid var(--line);padding:8px 0}
details.spot summary{cursor:pointer}
.ba{display:grid;grid-template-columns:1fr 1fr;gap:12px;margin-top:.7rem}
.side p{font-size:.9rem;margin:.5rem 0}
.lbl{font-size:.75rem;color:var(--mute);margin:.3rem 0;text-transform:uppercase;
letter-spacing:.05em}
ul.hid{font-size:.85rem;color:var(--mute);margin:.2rem 0;padding-left:1.2rem}
@media (max-width:760px){.ba{grid-template-columns:1fr}}
"""


def build_html():
    t = TAKE
    rows = [[inline(m["what"]), esc(m["stage"]), esc(m["revised"])] for m in t["metrics"]]
    inv = [[inline(i["what"]), esc(i["adopt"])] for i in t["invented"]]
    parts = [
        f"<h1>{esc(t['title'])}</h1>",
        '<p class="lead">Sources: <code>design/04_lantern_fair.ink</code> and '
        "<code>design/explorations/round7-lantern-fair/</code>. Checked by reading only.</p>",
        "".join(f"<p>{inline(x)}</p>" for x in t["summary"]),
        h_table(["What", "Stage", "Revised"], rows),
        "<h2>The 18 spots</h2>",
        '<p class="lead">Open a spot to see both versions, and what a reader must know '
        "that the lines don't show.</p>",
        "".join(h_spot(sid) for sid in SPOT_IDS),
        "<h2>What the rewrites showed</h2>",
        "<ul>" + "".join(f"<li>{inline(o)}</li>" for o in t["observations"]) + "</ul>",
        "<h2>Gaps round 6 did not cover</h2>",
        "".join(h_gap(g) for g in t["gaps"]),
        "<h2>Details the revised rewrite had to invent</h2>",
        h_table(["Detail", "Adopt?"], inv),
        "<h2>Open questions</h2>",
        "<ul>" + "".join(f"<li>{inline(q)}</li>" for q in t["open"]) + "</ul>",
    ]
    return ("<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\">"
            "<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">"
            "<title>Lantern Fair Comparison</title><style>" + CSS + "</style></head><body>"
            "<main>" + "".join(parts) + "</main></body></html>\n")


def main():
    with open(os.path.join(FAIR, "COMPARISON.md"), "w", encoding="utf-8") as f:
        f.write(build_md())
    with open(os.path.join(EXPLORE, "report-round7.html"), "w", encoding="utf-8") as f:
        f.write(build_html())


main()
