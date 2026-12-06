"""Build the round-6 review: round6-review/REVIEW.md and report-round6.html.

Both come from round6-review/synthesis.json plus each lens's findings.json.

    python3 -I design/explorations/build_report_round6.py "$PWD"
"""

import html
import json
import os
import re
import sys

ROOT = sys.argv[1]
EXPLORE = os.path.join(ROOT, "design", "explorations")
REVIEW = os.path.join(EXPLORE, "round6-review")
LENSES = ["keywords", "concepts", "writer", "locality", "prior-art", "minimal"]


def load(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


SYN = load(os.path.join(REVIEW, "synthesis.json"))
FIND = {lens: load(os.path.join(REVIEW, lens, "findings.json")) for lens in LENSES}
PROPOSALS = {
    (lens, p["id"]): p for lens in LENSES for p in FIND[lens]["proposals"]
}


def first_example(refs):
    for lens, pid in refs:
        p = PROPOSALS.get((lens, pid))
        assert p is not None, (lens, pid)
        if p["before"].strip() and p["after"].strip():
            return lens, p
    return None, None


# ---------------------------------------------------------------- markdown


def md_table(head, rows):
    out = ["| " + " | ".join(head) + " |", "|" + "---|" * len(head)]
    for row in rows:
        out.append("| " + " | ".join(c.replace("|", "\\|") for c in row) + " |")
    return out


def md_item(item, kind):
    out = []
    if kind == "adopt":
        out += [f"### {item['id']}. {item['title']}", "", item["why"], ""]
        out.append(f"- **Saves:** {item['saves']}")
        out.append(f"- **goals.md:** {item['goals']}")
        if item.get("note"):
            out.append(f"- **Note:** {item['note']}")
    else:
        out += [f"### {item['id']}. {item['question']}", ""]
        rows = [[o["label"], o["who"] or "-", o["pro"], o["con"]] for o in item["options"]]
        out += md_table(["Option", "Lenses", "For", "Against"], rows)
        out += ["", f"**Recommended: {item['recommend']}.** {item['why']}"]
    refs = ", ".join(f"[{lens}/{pid}]({lens}/REVIEW.md)" for lens, pid in item["refs"])
    if refs:
        out.append(f"- **From:** {refs}")
    lens, p = first_example(item["refs"])
    if p:
        out += ["", f"Before and after ({lens}):", "", "```", p["before"].rstrip(), "```",
                "", "```", p["after"].rstrip(), "```"]
    return out + [""]


def build_md():
    out = [f"# {SYN['title']}", "",
           "Made on 2026-12-06 from the six lens reviews in this folder ([BRIEF](BRIEF.md)).",
           "Built by `build_report_round6.py` from `synthesis.json` and each lens's",
           "`findings.json`; edit those, not this file. Checked by reading only.", ""]
    out += [" ".join(SYN["summary"]), "", "## Counts", ""]
    out += md_table(["What", "Today", "After the adopt list", "Source"],
                    [[c["what"], c["before"], c["after"], c["source"]] for c in SYN["counts"]])
    out += ["", "## Where the lenses agree", ""]
    rows = [[c["topic"]] + [c["lenses"].get(lens, "") for lens in LENSES]
            for c in SYN["convergence"]]
    out += md_table(["Topic"] + LENSES, rows)
    out += ["", "## Adopt: converging, cheap, no new goals.md change", ""]
    for item in SYN["adopt"]:
        out += md_item(item, "adopt")
    out += ["## Decide: the lenses disagree or only you know", ""]
    for item in SYN["decide"]:
        out += md_item(item, "decide")
    out += ["## Not recommended", ""]
    out += md_table(["Proposal", "From", "Why not"],
                    [[r["what"], r["from"], r["why"]] for r in SYN["reject"]])
    out += ["", "Later, tooling only: " +
            "; ".join(f"{r['what']} ({r['from']})" for r in SYN["later"]) + ".", ""]
    out += ["## Keep", ""] + [f"- {k}" for k in SYN["keep"]] + [""]
    out += ["## The lens reviews", ""]
    for lens in LENSES:
        out.append(f"- [{lens}]({lens}/REVIEW.md): {FIND[lens]['verdict']}")
    return "\n".join(out) + "\n"


# ---------------------------------------------------------------- html


def esc(text):
    return html.escape(text, quote=False)


def inline(text):
    parts = re.split(r"(`[^`]+`|\*\*[^*]+\*\*)", text)
    out = []
    for part in parts:
        if len(part) > 1 and part.startswith("`") and part.endswith("`"):
            out.append("<code>" + esc(part[1:-1]) + "</code>")
        elif len(part) > 4 and part.startswith("**") and part.endswith("**"):
            out.append("<b>" + esc(part[2:-2]) + "</b>")
        else:
            out.append(esc(part))
    return "".join(out)


def h_table(head, rows, cls=""):
    th = "".join(f"<th>{esc(h)}</th>" for h in head)
    body = "".join("<tr>" + "".join(f"<td>{inline(c)}</td>" for c in row) + "</tr>"
                   for row in rows)
    return f'<div class="tw"><table class="{cls}"><tr>{th}</tr>{body}</table></div>'


def h_example(refs):
    lens, p = first_example(refs)
    if not p:
        return ""
    return (f'<div class="ba"><div><div class="lbl">Before</div><pre>{esc(p["before"])}</pre>'
            f'</div><div><div class="lbl">After ({esc(lens)})</div>'
            f'<pre>{esc(p["after"])}</pre></div></div>')


def h_refs(refs):
    return ", ".join(f'<span class="tag">{esc(lens)}</span> <code>{esc(pid)}</code>'
                     for lens, pid in refs)


def h_adopt(item):
    note = f'<p class="note">{inline(item["note"])}</p>' if item.get("note") else ""
    return (f'<section class="card" id="{item["id"]}"><h3><span class="id">{item["id"]}</span>'
            f'{inline(item["title"])}</h3><p>{inline(item["why"])}</p>{note}'
            f'<dl><dt>Saves</dt><dd>{inline(item["saves"])}</dd>'
            f'<dt>goals.md</dt><dd>{inline(item["goals"])}</dd>'
            f'<dt>From</dt><dd>{h_refs(item["refs"])}</dd></dl>'
            f'{h_example(item["refs"])}</section>')


def h_decide(item):
    rows = []
    for o in item["options"]:
        mark = ' class="rec"' if o["label"].startswith(item["recommend"]) else ""
        rows.append(f"<tr{mark}><td>{inline(o['label'])}</td><td>{inline(o['who'] or '-')}"
                    f"</td><td>{inline(o['pro'])}</td><td>{inline(o['con'])}</td></tr>")
    table = ('<div class="tw"><table class="opts"><tr><th>Option</th><th>Lenses</th>'
             '<th>For</th><th>Against</th></tr>' + "".join(rows) + "</table></div>")
    refs = f'<p class="from">From: {h_refs(item["refs"])}</p>' if item["refs"] else ""
    return (f'<section class="card" id="{item["id"]}"><h3><span class="id">{item["id"]}</span>'
            f'{inline(item["question"])}</h3>{table}<p class="recline"><b>Recommended: '
            f'{inline(item["recommend"])}.</b> {inline(item["why"])}</p>{refs}'
            f'{h_example(item["refs"])}</section>')


def h_lens(lens):
    f = FIND[lens]
    rows = [[p["title"], p["kind"], " ".join(p["scores"][k] for k in
             ("ergonomics", "readability", "locality", "learnability")), p["confidence"]]
            for p in f["proposals"]]
    qs = "".join(f"<li>{inline(q)}</li>" for q in f["questions"])
    return (f'<details class="lens"><summary><b>{esc(lens)}</b>: {inline(f["verdict"])}'
            f'</summary>{h_table(["Proposal", "Kind", "E R L L", "Conf."], rows, "small")}'
            f'<h4>Questions</h4><ul>{qs}</ul><p class="from">Full text: '
            f'<code>round6-review/{esc(lens)}/REVIEW.md</code></p></details>')


CSS = """
:root{--bg:#fbfaf7;--fg:#1d1d1b;--mute:#6a675f;--line:#e2ded4;--card:#fff;
--acc:#2f6f5e;--accbg:#e6f1ec;--code:#f3f1ec;--warn:#8a5a14}
@media (prefers-color-scheme:dark){:root:not([data-theme="light"]){--bg:#171716;
--fg:#e9e6df;--mute:#a19d93;--line:#34322e;--card:#1f1f1d;--acc:#7cc7ae;
--accbg:#1d2e28;--code:#262522;--warn:#e0b065}}
:root[data-theme="dark"]{--bg:#171716;--fg:#e9e6df;--mute:#a19d93;--line:#34322e;
--card:#1f1f1d;--acc:#7cc7ae;--accbg:#1d2e28;--code:#262522;--warn:#e0b065}
*{box-sizing:border-box}
body{margin:0;background:var(--bg);color:var(--fg);
font:16px/1.55 ui-sans-serif,system-ui,-apple-system,"Segoe UI",sans-serif}
main{max-width:1040px;margin:0 auto;padding:32px 16px 80px}
h1{font-size:1.9rem;margin:0 0 .4rem}h2{margin:2.6rem 0 .8rem;font-size:1.35rem;
border-bottom:1px solid var(--line);padding-bottom:.3rem}
h3{font-size:1.05rem;margin:0 0 .5rem;display:flex;gap:.6rem;align-items:baseline}
.id{font:600 .8rem ui-monospace,monospace;color:var(--acc);background:var(--accbg);
padding:1px 7px;border-radius:4px;flex:none}
.lead{color:var(--mute);margin:0 0 1rem}.summary p{margin:.4rem 0}
code{font:.88em ui-monospace,SFMono-Regular,Menlo,monospace;background:var(--code);
padding:0 4px;border-radius:3px}
pre{font:12.5px/1.45 ui-monospace,SFMono-Regular,Menlo,monospace;background:var(--code);
padding:10px 12px;border-radius:6px;overflow-x:auto;margin:0}
.tw{overflow-x:auto;margin:.6rem 0}
table{border-collapse:collapse;width:100%;font-size:.9rem}
th,td{border-bottom:1px solid var(--line);padding:6px 8px;text-align:left;vertical-align:top}
th{color:var(--mute);font-weight:600}
table.small{font-size:.82rem}
tr.rec td{background:var(--accbg)}
.card{background:var(--card);border:1px solid var(--line);border-radius:10px;
padding:16px 18px;margin:14px 0}
dl{display:grid;grid-template-columns:max-content 1fr;gap:2px 12px;margin:.6rem 0;
font-size:.9rem}dt{color:var(--mute)}dd{margin:0}
.note{color:var(--warn);font-size:.92rem}.from{font-size:.85rem;color:var(--mute)}
.tag{font-size:.75rem;border:1px solid var(--line);border-radius:10px;padding:0 6px}
.ba{display:grid;grid-template-columns:1fr 1fr;gap:10px;margin-top:.8rem}
.lbl{font-size:.75rem;color:var(--mute);margin-bottom:3px;text-transform:uppercase;
letter-spacing:.05em}
@media (max-width:760px){.ba{grid-template-columns:1fr}}
.counts td:nth-child(3){color:var(--acc);font-weight:600}
details.lens{border-top:1px solid var(--line);padding:10px 0}
details.lens summary{cursor:pointer}ul.keep li{margin:.25rem 0}
"""


def build_html():
    s = SYN
    conv = [[c["topic"]] + [c["lenses"].get(lens, "") for lens in LENSES]
            for c in s["convergence"]]
    parts = [
        f"<h1>{esc(s['title'])}</h1>",
        '<p class="lead">Six lens reviews, merged. Checked by reading only: no parser '
        "exists. Sources: <code>design/explorations/round6-review/</code>.</p>",
        '<div class="summary">' + "".join(f"<p>{inline(x)}</p>" for x in s["summary"])
        + "</div>",
        h_table(["What", "Today", "After the adopt list", "Source"],
                [[c["what"], c["before"], c["after"], c["source"]] for c in s["counts"]],
                "counts"),
        "<h2>Where the lenses agree</h2>",
        h_table(["Topic"] + LENSES, conv, "small"),
        "<h2>Adopt: converging, cheap, no new goals.md change</h2>",
        "".join(h_adopt(x) for x in s["adopt"]),
        "<h2>Decide: the lenses disagree, or only you know</h2>",
        "".join(h_decide(x) for x in s["decide"]),
        "<h2>Not recommended</h2>",
        h_table(["Proposal", "From", "Why not"],
                [[r["what"], r["from"], r["why"]] for r in s["reject"]]),
        "<p>Later, tooling only: " + "; ".join(
            f"{inline(r['what'])} ({esc(r['from'])})" for r in s["later"]) + ".</p>",
        "<h2>Keep</h2>",
        '<ul class="keep">' + "".join(f"<li>{inline(k)}</li>" for k in s["keep"]) + "</ul>",
        "<h2>The six lenses</h2>",
        '<p class="from">Scores: ergonomics, readability, locality, learnability.</p>',
        "".join(h_lens(lens) for lens in LENSES),
    ]
    return ("<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\">"
            "<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">"
            "<title>Stage Review</title><style>" + CSS + "</style></head><body><main>"
            + "".join(parts) + "</main></body></html>\n")


def main():
    with open(os.path.join(REVIEW, "REVIEW.md"), "w", encoding="utf-8") as f:
        f.write(build_md())
    with open(os.path.join(EXPLORE, "report-round6.html"), "w", encoding="utf-8") as f:
        f.write(build_html())


main()
