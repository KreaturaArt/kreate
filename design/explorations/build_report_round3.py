"""Build design/explorations/report-round3.html: round 3, topics on top of the card design.

Usage (from the repo root):
    python3 -I design/explorations/build_report_round3.py "$PWD"
    python3 -I design/explorations/build_report_round3.py "$PWD" --t3 out.html
"""
import html
import json
import os
import re
import sys

ROOT = sys.argv[1]
T3 = len(sys.argv) > 2 and sys.argv[2] == "--t3"
EXPLORE = os.path.join(ROOT, "design", "explorations")
ROUND = os.path.join(EXPLORE, "round3")
OUT = sys.argv[3] if T3 else os.path.join(EXPLORE, "report-round3.html")

# slug, group
TOPICS = [
    ("dialogs", "Question"),
    ("i18n", "Question"),
    ("decl-vs-effect", "cards.md §15.1"),
    ("counts-vs-qualities", "cards.md §15.2"),
    ("then-jump", "cards.md §15.3"),
    ("again-default", "cards.md §15.4"),
    ("reserved-words", "cards.md §15.5"),
    ("ago-semantics", "cards.md §15.6"),
    ("one-row-branches", "E trade-off"),
    ("side-card-order", "E trade-off"),
    ("inline-choices", "E trade-off"),
]

# Hand-written: what each recommendation costs in keywords.
KEYWORDS = {
    "dialogs": "+`character`",
    "i18n": "+`plural`",
    "decl-vs-effect": "+`quality`",
    "counts-vs-qualities": "none",
    "then-jump": "`then` → `ask`",
    "again-default": "`arrival` → `once`",
    "reserved-words": "none; built-ins become `@name`",
    "ago-semantics": "none",
    "one-row-branches": "+`also`",
    "side-card-order": "+`with`",
    "inline-choices": "+`once`",
}

# Hand-written: how the recommendations interact.
FIT = [
    ("Keyword budget",
     "Taken together the recommendations add `quality`, `also`, `with`, `character` and `plural`, "
     "and swap `then` → `ask` and `arrival` → `once` (inline-choices wants the same `once`). "
     "That is 31 → 36 reserved words. Reserved-words' dot names and `@` built-ins free 17 "
     "built-in names and every item name, so writers lose fewer names overall."),
    ("Counts: one form or two",
     "Counts-vs-qualities makes history a member (`booth.times`, `look.ago`) and the bare name an "
     "error. Ago-semantics and dialogs read a bare area name as its visit count (`harbour`). "
     "They merge cleanly as `harbour.times` (visits) and `customer.ago` (picks since the visit "
     "began)."),
    ("`arrival`",
     "Again-default drops `arrival`: a card without options plays once per visit anyway. Dialogs "
     "keeps `arrival` and narrows it to \"only at the start of a visit\". One of the two must give "
     "way; again-default's rule covers dialogs' greeting card if the greeting sits on top of the "
     "pile."),
    ("Reading position",
     "Then-jump's `ask` keeps up to 8 waiting asks in the saved state, so cards.md §1's "
     "\"nothing tracks a reading position inside a card\" goes. Its fallback (forward-only `then`) "
     "keeps it."),
    ("`finish`",
     "Dialogs makes `finish` end the run (one conversation), not the story; the story idles with "
     "its state and the host starts any area by path. That changes the host interface (§10) and "
     "what 01's ending means."),
    ("Text only in text lines",
     "I18n requires reader-facing text to live only in `|` and `?` lines, so text formulas become "
     "`if n == 0: | no coins` and quoted strings are never translated. That touches 02's "
     "`coin_text` and `stall_name`, 03's `room_name`, and decl-vs-effect's `quality` lines."),
    ("Inline forms",
     "I18n adds `{plural n: …}` next to `{if}` and the variations. Inline-choices' spacing rule, "
     "nesting (3 deep) and `once` apply to it too."),
    ("Speakers",
     "Dialogs' spoken lines `mara: (stern) | text` start with a name, like effects. "
     "`IDENT :` decides at k = 2, and decl-vs-effect's `quality` keyword keeps declarations "
     "apart. Speakers also give translators context (i18n) and voice-over IDs."),
    ("goals.md",
     "Changes are proposed by dialogs (folders as namespaces, a Departures row), i18n (`///` notes; "
     "invisible direction controls), reserved-words (dot names, `@` built-ins), counts and "
     "ago-semantics (one Namespaces sentence each, best merged), then-jump and again-default "
     "(Decided questions bullets) and one-row-branches (§3.6). None is applied."),
]


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def esc(text):
    return html.escape(text, quote=False)


def md_inline(text):
    parts = re.split(r"(`[^`]+`)", text)
    return "".join("<code>" + esc(p[1:-1]) + "</code>" if p.startswith("`") and p.endswith("`")
                   and len(p) > 1 else esc(p) for p in parts)


def prose_html(text):
    out, depth, buf = [], 0, ""
    for ch in text:
        if ch == "{":
            if depth == 0:
                out.append(esc(buf))
                buf = ""
            depth += 1
            buf += ch
        elif ch == "}" and depth > 0:
            depth -= 1
            buf += ch
            if depth == 0:
                out.append('<span class="lg">' + esc(buf) + "</span>")
                buf = ""
        else:
            buf += ch
    out.append(esc(buf) if depth == 0 else '<span class="lg">' + esc(buf) + "</span>")
    return "".join(out)


def find_text_start(line):
    """Index of the first `|` or `?` sigil outside quotes and braces, or -1."""
    quoted, depth = False, 0
    for i, ch in enumerate(line):
        if ch == '"':
            quoted = not quoted
        elif not quoted and ch == "{":
            depth += 1
        elif not quoted and ch == "}":
            depth = max(depth - 1, 0)
        elif not quoted and depth == 0 and ch in "|?":
            return i
        elif not quoted and line.startswith("//", i):
            return -1
    return -1


def split_comment(line):
    quoted = False
    for i, ch in enumerate(line):
        if ch == '"':
            quoted = not quoted
        if not quoted and line.startswith("//", i):
            return line[:i], line[i:]
    return line, ""


HEAD = re.compile(r"^(area|card|formula|routine|host|character|kind|quality|fixed)\b")
CLOSE = re.compile(r"^(end\b|else\b|also\b)")
CHOICE = re.compile(r"^(do|say)\b")


def render_krt(text):
    rows = []
    for number, line in enumerate(text.rstrip("\n").split("\n"), 1):
        s = line.lstrip()
        if s.startswith("//"):
            body = f'<span class="cm">{esc(line)}</span>'
        elif s.startswith("#"):
            body = f'<span class="tg">{prose_html(line)}</span>'
        elif s.startswith("|"):
            body = f'<span class="pr">{prose_html(line)}</span>'
        else:
            kind = ("hd" if HEAD.match(s) else "cl" if CLOSE.match(s)
                    else "ch" if CHOICE.match(s) else "cd")
            at = find_text_start(line)
            if at >= 0:
                cls = "pr" if line[at] == "|" else "ch"
                body = (f'<span class="{kind}">{esc(line[:at])}</span>'
                        f'<span class="{cls}">{prose_html(line[at:])}</span>')
            else:
                code, comment = split_comment(line)
                body = (f'<span class="{kind}">{esc(code)}</span>'
                        + (f'<span class="cm">{esc(comment)}</span>' if comment else ""))
        rows.append(f'<span class="ln">{number}</span>{body}')
    return "\n".join(rows)


def render_plain(text):
    rows = []
    for number, line in enumerate(text.rstrip("\n").split("\n"), 1):
        s = line.lstrip()
        cls = "cm" if s.startswith("#") else "pr" if s.startswith(("msgstr", "<target")) else "cd"
        rows.append(f'<span class="ln">{number}</span><span class="{cls}">{esc(line)}</span>')
    return "\n".join(rows)


def snippet(text):
    if not text:
        return ""
    return f'<pre class="snip"><code>{render_krt(text)}</code></pre>'


def items(values):
    return "".join(f"<li>{md_inline(v)}</li>" for v in values)


VERDICT = {"recommended": "rec", "viable": "via", "rejected": "rej"}

summaries = {slug: json.load(open(os.path.join(ROUND, slug, "summary.json"))) for slug, _ in TOPICS}

# ------------------------------------------------------------------ overview
overview = []
for slug, group in TOPICS:
    s = summaries[slug]
    rec = next((o["name"] for o in s["options"] if o["verdict"] == "recommended"), "—")
    recs = [o["name"] for o in s["options"] if o["verdict"] == "recommended"]
    goals = "yes" if s["goals_changes"] and not str(s["goals_changes"][0]).startswith("None") else "no"
    overview.append(
        f'<tr><td><span class="grp">{esc(group)}</span><a href="#t-{slug}">{md_inline(s["title"])}</a></td>'
        f'<td>{md_inline(" + ".join(recs) or rec)}</td><td>{md_inline(KEYWORDS[slug])}</td>'
        f'<td class="g-{goals}">{goals}</td></tr>')

fit = "".join(f"<li><b>{md_inline(t)}.</b> {md_inline(b)}</li>" for t, b in FIT)

# ------------------------------------------------------------------ topics
nav, sections = [], []
for slug, group in TOPICS:
    s = summaries[slug]
    nav.append(f'<a href="#t-{slug}">{md_inline(s["title"])}</a>')
    options = []
    for o in s["options"]:
        v = VERDICT.get(o["verdict"], "via")
        tv = o.get("translator_view")
        tv_html = (f'<div class="sub">What the translator receives</div><pre class="snip"><code>'
                   f'{render_plain(tv)}</code></pre>') if tv else ""
        options.append(f"""
<article class="opt {v}">
  <header><h4>{md_inline(o['name'])}</h4><span class="verdict {v}">{esc(o['verdict'])}</span></header>
  <p>{md_inline(o['idea'])}</p>
  {snippet(o.get('example', ''))}
  {tv_html}
  <div class="pc"><div><div class="sub">For</div><ul>{items(o.get('pros', []))}</ul></div>
  <div><div class="sub">Against</div><ul>{items(o.get('cons', []))}</ul></div></div>
  <p class="gf"><b>goals.md:</b> {md_inline(o.get('goals_fit', ''))}</p>
</article>""")
    goals = s["goals_changes"] or ["none"]
    files = []
    base = os.path.join(ROUND, slug)
    for dirpath, _, names in sorted(os.walk(base)):
        for name in sorted(names):
            if name in ("NOTES.md", "summary.json"):
                continue
            path = os.path.join(dirpath, name)
            rel = os.path.relpath(path, base)
            text = read(path)
            body = render_krt(text) if name.endswith(".krt") else render_plain(text)
            lines = text.rstrip("\n").count("\n") + 1
            files.append(f'<details class="file"><summary><code>{esc(rel)}</code>'
                         f'<span class="meta">{lines} lines</span></summary>'
                         f'<pre><code>{body}</code></pre></details>')
    sections.append(f"""
<section class="topic" id="t-{slug}">
  <header class="th"><span class="grp">{esc(group)}</span><h2>{md_inline(s['title'])}</h2></header>
  <p class="problem">{md_inline(s['problem'])}</p>
  <div class="rec"><div class="sub">Recommendation</div><p>{md_inline(s['recommendation'])}</p></div>
  <div class="opts">{''.join(options)}</div>
  <details><summary>Proposed goals.md changes ({len(s['goals_changes'])})</summary><ul>{items(goals)}</ul></details>
  <details><summary>Proposed cards.md changes ({len(s['cards_changes'])})</summary><ul>{items(s['cards_changes'])}</ul></details>
  <details><summary>Files ({len(files)})</summary>{''.join(files) or '<p>none</p>'}
    <p class="path">Notes: <code>design/explorations/round3/{slug}/NOTES.md</code></p></details>
</section>""")

LIGHT = """--bg:#f7f6f2; --panel:#ffffff; --ink:#1d1c1a; --muted:#6b6862; --line:#e3e0d8;
  --code-bg:#fbfaf7; --ln:#b3aea4; --rec:#2f8a57; --via:#a06a00; --rej:#9a958b; --accent:#2a62b8;
  --pr:#1d1c1a; --lg:#8a3fb0; --cm:#9a958b; --tg:#a06a00; --ch:#b4351c; --hd:#2a62b8; --cl:#8f8a80; --cd:#3d5a73;
  --rec-bg:rgba(47,138,87,.08);"""
DARK = """--bg:#141413; --panel:#1c1c1a; --ink:#ecebe6; --muted:#a19d94; --line:#2f2e2a;
  --code-bg:#181817; --ln:#5b5852; --rec:#6cc795; --via:#e0b050; --rej:#77736b; --accent:#7aa7f0;
  --pr:#ecebe6; --lg:#c992ea; --cm:#77736b; --tg:#e0b050; --ch:#f08a70; --hd:#7aa7f0; --cl:#8a867d; --cd:#9fb8cc;
  --rec-bg:rgba(108,199,149,.08);"""
T3_VARS = """--bg:transparent; --panel:var(--card); --ink:var(--foreground); --muted:var(--muted-foreground);
  --line:var(--border); --code-bg:var(--code-background); --ln:var(--muted-foreground);
  --rec:var(--success); --via:var(--warning); --rej:var(--muted-foreground); --accent:var(--info);
  --pr:var(--foreground); --lg:var(--chart-5); --cm:var(--muted-foreground); --tg:var(--warning);
  --ch:var(--destructive); --hd:var(--info); --cl:var(--muted-foreground); --cd:var(--chart-4);
  --rec-bg:var(--secondary);"""

if T3:
    theme = ":root {" + T3_VARS + "}"
else:
    theme = (":root {" + LIGHT + "}\n@media (prefers-color-scheme: dark) { :root:not([data-theme=\"light\"]) {"
             + DARK + "} }\n:root[data-theme=\"dark\"] {" + DARK + "}")
radius = "var(--radius)" if T3 else "10px"

CSS = theme + """
* { box-sizing:border-box; }
body { margin:0; """ + ("" if T3 else "background:var(--bg); ") + """color:var(--ink);
  font:14px/1.5 ui-sans-serif, system-ui, -apple-system, "Segoe UI", sans-serif; }
main { """ + ("padding:0 0 16px;" if T3 else "max-width:1500px; margin:0 auto; padding:28px 16px 64px;") + """ }
h1 { font-size:24px; margin:0 0 6px; } h2 { font-size:19px; margin:0; } h4 { font-size:14px; margin:0; }
code { font:12.5px/1.45 ui-monospace, SFMono-Regular, Menlo, monospace; }
p code, li code, td code, h2 code, h4 code { background:var(--code-bg); border:1px solid var(--line);
  border-radius:4px; padding:0 3px; }
.lead { color:var(--muted); max-width:900px; }
.box { background:var(--panel); border:1px solid var(--line); border-radius:RADIUS; padding:14px 16px; margin:16px 0; }
table { border-collapse:collapse; width:100%; }
th, td { text-align:left; vertical-align:top; padding:7px 9px; border-bottom:1px solid var(--line); }
th { color:var(--muted); font-weight:600; font-size:12px; text-transform:uppercase; letter-spacing:.04em; }
td a { color:var(--accent); text-decoration:none; font-weight:600; }
.grp { display:block; font-size:11px; color:var(--muted); text-transform:uppercase; letter-spacing:.05em; }
.g-yes { color:var(--via); font-weight:600; } .g-no { color:var(--muted); }
.fit li { margin:6px 0; }
nav.toc { display:flex; flex-wrap:wrap; gap:6px; margin:12px 0 4px; }
nav.toc a { font-size:12.5px; color:var(--accent); text-decoration:none; border:1px solid var(--line);
  border-radius:999px; padding:2px 10px; background:var(--panel); }
.topic { border-top:2px solid var(--line); margin-top:30px; padding-top:16px; scroll-margin-top:8px; }
.problem { max-width:1000px; }
.rec { background:var(--rec-bg); border-left:3px solid var(--rec); border-radius:RADIUS; padding:10px 14px; margin:10px 0 14px; }
.rec p { margin:4px 0 0; }
.sub { font-size:11px; color:var(--muted); text-transform:uppercase; letter-spacing:.05em; font-weight:600; margin-top:8px; }
.opts { display:grid; grid-template-columns:repeat(auto-fill, minmax(min(100%, 380px), 1fr)); gap:12px; }
.opt { background:var(--panel); border:1px solid var(--line); border-radius:RADIUS; padding:12px 14px; min-width:0; }
.opt.rec { border-color:var(--rec); box-shadow:inset 0 3px 0 var(--rec); }
.opt.rej { opacity:.82; }
.opt header { display:flex; gap:8px; justify-content:space-between; align-items:baseline; }
.opt p { margin:8px 0; }
.verdict { font-size:11px; font-weight:700; text-transform:uppercase; letter-spacing:.05em; white-space:nowrap; }
.verdict.rec { color:var(--rec); } .verdict.via { color:var(--via); } .verdict.rej { color:var(--rej); }
.pc { display:grid; grid-template-columns:1fr 1fr; gap:10px; }
.pc ul { margin:4px 0; padding-left:18px; font-size:13px; }
.gf { font-size:12.5px; color:var(--muted); }
pre { margin:6px 0; background:var(--code-bg); border:1px solid var(--line); border-radius:6px;
  padding:8px 10px; overflow:auto; }
pre.snip code { font-size:11.5px; }
pre code { white-space:pre; display:block; }
details { margin:8px 0; } summary { cursor:pointer; color:var(--accent); font-weight:600; }
details ul li { margin:4px 0; }
details.file { margin:6px 0 6px 12px; } details.file summary { font-weight:400; color:var(--ink); }
details.file pre { max-height:CODEH; }
.meta { color:var(--muted); font-size:12px; margin-left:8px; }
.path { color:var(--muted); font-size:12.5px; }
.ln { display:inline-block; width:3ch; margin-right:10px; text-align:right; color:var(--ln); user-select:none; }
.pr { color:var(--pr); } .lg { color:var(--lg); } .cm { color:var(--cm); font-style:italic; }
.tg { color:var(--tg); } .ch { color:var(--ch); } .hd { color:var(--hd); font-weight:600; }
.cl { color:var(--cl); } .cd { color:var(--cd); }
@media (max-width:640px) { .pc { grid-template-columns:1fr; } }
""".replace("RADIUS", radius).replace("CODEH", "560px" if T3 else "70vh")

page = f"""<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Card design, round 3</title>
<style>{CSS}</style></head>
<body><main>
{"" if T3 else "<h1>Card design, round 3</h1>"}
<p class="lead">Eleven explorations on top of the card design
(<code>design/cards.md</code>): two questions (many small dialogs with characters, i18n) and one per
known weak spot (§15 and E's trade-offs). Each was written by a separate subagent; nothing here is
decided, and no claim was checked by a parser.</p>
<div class="box"><table><thead><tr><th>Topic</th><th>Recommended</th><th>Keywords</th><th>goals.md change</th></tr></thead>
<tbody>{''.join(overview)}</tbody></table></div>
<div class="box"><h2>How the recommendations fit together</h2><ul class="fit">{fit}</ul></div>
<nav class="toc">{''.join(nav)}</nav>
{''.join(sections)}
</main></body></html>
"""

with open(OUT, "w", encoding="utf-8") as f:
    f.write(page)
print(OUT, len(page))
