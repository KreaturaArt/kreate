"""Build design/explorations/report.html from the three exploration directories."""
import html
import json
import os
import re
import sys

ROOT = sys.argv[1]  # repo root
DESIGN = os.path.join(ROOT, "design")
EXPLORE = os.path.join(DESIGN, "explorations")
T3 = len(sys.argv) > 2 and sys.argv[2] == "--t3"
OUT = sys.argv[3] if T3 else os.path.join(EXPLORE, "report.html")

STORIES = [
    ("01_last_ferry", "01 · The Last Ferry", "Linear conversation: weave, glue, choices"),
    ("02_market_days", "02 · Market Days", "Numeric loop: state, functions, tunnels"),
    ("03_lighthouse_night", "03 · Lighthouse Night", "World simulation: lists, threads"),
]
DESIGNS = [
    ("ink", "ink (original)", None),
    ("a", "A · Script", "a-script"),
    ("b", "B · Code", "b-code"),
    ("c", "C · Storylets", "c-storylets"),
]


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def esc(text):
    return html.escape(text, quote=False)


def prose_html(text):
    """Escape prose and mark {inline logic} spans."""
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


def split_comment(line):
    """Split a code line at a // outside double quotes."""
    quoted = False
    for i, ch in enumerate(line):
        if ch == '"':
            quoted = not quoted
        if not quoted and line.startswith("//", i):
            return line[:i], line[i:]
    return line, ""


def classify(design, line):
    s = line.lstrip()
    if s.startswith("//"):
        return "cm"
    if design == "ink":
        if s.startswith("#"):
            return "tg"
        if s.startswith(("*", "+")):
            return "ch"
        if s.startswith("="):
            return "hd"
        if s.startswith(("~", "->", "<-", "{", "}", "VAR", "CONST", "LIST", "EXTERNAL")):
            return "cd"
        if s.startswith("-"):
            return "ch"
        return "pr" if s else ""
    if design == "a":
        if s.startswith("|"):
            return "pr"
        if s.startswith("#"):
            return "tg"
        if s.startswith(("*", "+", "- ", "-(")) or s == "-":
            return "ch"
        if s.startswith("="):
            return "hd"
        if s.startswith(";"):
            return "cl"
        return "cd" if s else ""
    if design == "b":
        if s.startswith("\\\\"):
            return "pr"
        if s.startswith("tag "):
            return "tg"
        if re.match(r"^(\w+:\s*)?(if \(.*\)\s*)?(choice|sticky|menu|fallback)\b", s):
            return "ch"
        if re.match(r"^(pub\s+)?(scene|fn|extern)\b", s):
            return "hd"
        if s.startswith("}"):
            return "cl"
        return "cd" if s else ""
    # c
    if s.startswith("|"):
        return "pr"
    if s.startswith("?"):
        return "pr"
    if s.startswith("#"):
        return "tg"
    if re.match(r"^(choice|ask)\b", s):
        return "ch"
    if re.match(r"^(deck|beat|rule)\b", s):
        return "hd"
    if s in ("end",) or s.startswith(("end ", "else")):
        return "cl"
    return "cd" if s else ""


def render_code(design, text):
    rows = []
    for number, line in enumerate(text.rstrip("\n").split("\n"), 1):
        kind = classify(design, line)
        if kind == "pr":
            body = prose_html(line)
        elif kind in ("cd", "ch", "hd", "cl", "tg"):
            code, comment = split_comment(line)
            body = esc(code) + ('<span class="cm">' + esc(comment) + "</span>" if comment else "")
        else:
            body = esc(line)
        cls = f' class="{kind}"' if kind else ""
        rows.append(f'<span class="ln">{number}</span><span{cls}>{body}</span>')
    return "\n".join(rows)


def md_inline(text):
    """Escape text and render `code` spans."""
    parts = re.split(r"(`[^`]+`)", text)
    out = []
    for part in parts:
        if part.startswith("`") and part.endswith("`") and len(part) > 1:
            out.append("<code>" + esc(part[1:-1]) + "</code>")
        else:
            out.append(esc(part))
    return "".join(out)


summaries = {}
for key, _, folder in DESIGNS:
    if folder:
        summaries[key] = json.load(open(os.path.join(EXPLORE, folder, "summary.json")))

# Line counts per story per design.
counts = {}
sources = {}
for stem, _, _ in STORIES:
    for key, _, folder in DESIGNS:
        path = os.path.join(DESIGN, stem + ".ink") if folder is None else os.path.join(
            EXPLORE, folder, stem + ".kr")
        text = read(path)
        sources[(stem, key)] = text
        counts[(stem, key)] = text.rstrip("\n").count("\n") + 1

# ---------------------------------------------------------------- overview cards
cards = []
for key, title, folder in DESIGNS[1:]:
    s = summaries[key]
    sig = "".join(
        f"<tr><td><code>{esc(x['sigil'])}</code></td><td>{md_inline(x['meaning'])}</td></tr>"
        for x in s["line_sigils"])
    strengths = "".join(f"<li>{md_inline(x)}</li>" for x in s["strengths"])
    weaknesses = "".join(f"<li>{md_inline(x)}</li>" for x in s["weaknesses"])
    cards.append(f"""
<article class="card d-{key}">
  <header><span class="badge">{key.upper()}</span><h3>{esc(title.split(' · ')[1])}</h3></header>
  <p class="tagline">{md_inline(s['tagline'])}</p>
  <dl>
    <dt>Nesting</dt><dd>{md_inline(s['nesting'])}</dd>
  </dl>
  <details><summary>Line sigils ({len(s['line_sigils'])})</summary>
    <table class="sig">{sig}</table></details>
  <details><summary>Strengths ({len(s['strengths'])})</summary><ul>{strengths}</ul></details>
  <details><summary>Weaknesses ({len(s['weaknesses'])})</summary><ul>{weaknesses}</ul></details>
  <p class="spec">Full spec: <code>design/explorations/{folder}/SPEC.md</code></p>
</article>""")

# ---------------------------------------------------------------- open questions table
qrows = []
for field, label in (("namespaces", "Namespaces"), ("sigils", "Sigils"),
                     ("features", "Which ink features to keep")):
    cells = "".join(f'<td class="d-{k}">{md_inline(summaries[k][field])}</td>'
                    for k, _, f in DESIGNS[1:])
    qrows.append(f"<tr><th scope=row>{label}</th>{cells}</tr>")

# ---------------------------------------------------------------- line counts table
crow = []
for stem, title, _ in STORIES:
    cells = "".join(f"<td>{counts[(stem, k)]}</td>" for k, _, _ in DESIGNS)
    crow.append(f"<tr><th scope=row>{esc(title)}</th>{cells}</tr>")
totals = "".join(f"<td><b>{sum(counts[(s, k)] for s, _, _ in STORIES)}</b></td>"
                 for k, _, _ in DESIGNS)
crow.append(f"<tr class=total><th scope=row>Total</th>{totals}</tr>")

# ---------------------------------------------------------------- story panels
tabs, panels = [], []
for index, (stem, title, sub) in enumerate(STORIES):
    selected = "true" if index == 0 else "false"
    tabs.append(f'<button role="tab" aria-selected="{selected}" data-story="{stem}">'
                f'{esc(title)}<small>{esc(sub)}</small></button>')
    cols = []
    for key, label, folder in DESIGNS:
        ext = ".ink" if folder is None else ".kr"
        path = f"design/{stem}{ext}" if folder is None else f"design/explorations/{folder}/{stem}{ext}"
        cols.append(f"""
<section class="col d-{key}" data-design="{key}">
  <header><span class="badge">{key.upper() if key != 'ink' else 'ink'}</span>
    <span class="label">{esc(label)}</span>
    <span class="meta">{counts[(stem, key)]} lines</span></header>
  <div class="path"><code>{esc(path)}</code></div>
  <pre><code>{render_code(key, sources[(stem, key)])}</code></pre>
</section>""")
    hidden = "" if index == 0 else " hidden"
    panels.append(f'<div class="panel" data-story="{stem}"{hidden}><div class="cols">{"".join(cols)}</div></div>')

toggles = "".join(
    f'<label class="tog d-{k}"><input type="checkbox" checked data-toggle="{k}"> {esc(label)}</label>'
    for k, label, _ in DESIGNS)

page = f"""<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>kreate syntax explorations</title>
<style>
:root {{
  --bg:#f7f6f2; --panel:#ffffff; --ink:#1d1c1a; --muted:#6b6862; --line:#e3e0d8;
  --code-bg:#fbfaf7; --ln:#b3aea4;
  --c-ink:#6b6862; --c-a:#b4541c; --c-b:#2a62b8; --c-c:#2f8a57;
  --pr:#1d1c1a; --lg:#8a3fb0; --cm:#9a958b; --tg:#a06a00; --ch:#b4351c; --hd:#2a62b8; --cl:#b3aea4; --cd:#3d5a73;
  --pr-bg:rgba(255,214,120,.16);
}}
@media (prefers-color-scheme: dark) {{ :root:not([data-theme="light"]) {{
  --bg:#141413; --panel:#1c1c1a; --ink:#ecebe6; --muted:#a19d94; --line:#2f2e2a;
  --code-bg:#181817; --ln:#5b5852;
  --c-ink:#a19d94; --c-a:#f0884e; --c-b:#7aa7f0; --c-c:#6cc795;
  --pr:#ecebe6; --lg:#c992ea; --cm:#77736b; --tg:#e0b050; --ch:#f08a70; --hd:#7aa7f0; --cl:#5b5852; --cd:#9fb8cc;
  --pr-bg:rgba(255,214,120,.07);
}} }}
:root[data-theme="dark"] {{
  --bg:#141413; --panel:#1c1c1a; --ink:#ecebe6; --muted:#a19d94; --line:#2f2e2a;
  --code-bg:#181817; --ln:#5b5852;
  --c-ink:#a19d94; --c-a:#f0884e; --c-b:#7aa7f0; --c-c:#6cc795;
  --pr:#ecebe6; --lg:#c992ea; --cm:#77736b; --tg:#e0b050; --ch:#f08a70; --hd:#7aa7f0; --cl:#5b5852; --cd:#9fb8cc;
  --pr-bg:rgba(255,214,120,.07);
}}
* {{ box-sizing:border-box; }}
body {{ margin:0; background:var(--bg); color:var(--ink);
  font:15px/1.5 ui-sans-serif, system-ui, -apple-system, "Segoe UI", sans-serif; }}
main {{ max-width:1800px; margin:0 auto; padding:28px 16px 64px; }}
h1 {{ font-size:28px; margin:0 0 4px; letter-spacing:-.01em; }}
h2 {{ font-size:19px; margin:40px 0 12px; }}
p.lede {{ color:var(--muted); max-width:860px; margin:0 0 8px; }}
code {{ font-family:ui-monospace, "SF Mono", Menlo, Consolas, monospace; font-size:.92em; }}
.badge {{ display:inline-block; min-width:28px; padding:1px 7px; border-radius:6px; font-weight:700;
  font-size:12px; text-align:center; color:#fff; background:var(--accent); }}
.d-ink {{ --accent:var(--c-ink); }} .d-a {{ --accent:var(--c-a); }}
.d-b {{ --accent:var(--c-b); }} .d-c {{ --accent:var(--c-c); }}
.cards {{ display:grid; grid-template-columns:repeat(auto-fit, minmax(300px, 1fr)); gap:14px; }}
.card {{ background:var(--panel); border:1px solid var(--line); border-top:4px solid var(--accent);
  border-radius:10px; padding:14px 16px; }}
.card header {{ display:flex; gap:10px; align-items:center; }}
.card h3 {{ margin:0; font-size:17px; }}
.tagline {{ font-weight:600; margin:10px 0; }}
dl {{ margin:0 0 8px; }} dt {{ font-size:12px; text-transform:uppercase; letter-spacing:.05em; color:var(--muted); }}
dd {{ margin:2px 0 8px; }}
details {{ border-top:1px solid var(--line); padding:6px 0; }}
summary {{ cursor:pointer; font-weight:600; font-size:14px; }}
details ul {{ margin:6px 0 0; padding-left:18px; }} details li {{ margin:3px 0; }}
table.sig {{ border-collapse:collapse; margin-top:6px; font-size:13.5px; }}
table.sig td {{ border-top:1px solid var(--line); padding:3px 8px 3px 0; vertical-align:top; }}
table.sig td:first-child {{ white-space:nowrap; }}
.spec {{ color:var(--muted); font-size:13px; margin:8px 0 0; }}
.tablewrap {{ overflow-x:auto; }}
table.q {{ border-collapse:separate; border-spacing:0; width:100%; min-width:760px; background:var(--panel);
  border:1px solid var(--line); border-radius:10px; overflow:hidden; }}
table.q th, table.q td {{ padding:10px 12px; vertical-align:top; border-top:1px solid var(--line); text-align:left; }}
table.q thead th {{ border-top:0; font-size:13px; }}
table.q tbody th {{ width:150px; font-size:14px; }}
table.q td {{ border-left:3px solid var(--accent); }}
table.counts {{ border-collapse:collapse; background:var(--panel); border:1px solid var(--line); border-radius:10px; }}
table.counts th, table.counts td {{ padding:6px 14px; border-top:1px solid var(--line); text-align:right;
  font-variant-numeric:tabular-nums; }}
table.counts th[scope=row] {{ text-align:left; font-weight:500; }}
table.counts thead th {{ border-top:0; }}
.tabs {{ display:flex; gap:8px; flex-wrap:wrap; margin:6px 0 12px; }}
.tabs button {{ font:inherit; color:var(--ink); background:var(--panel); border:1px solid var(--line);
  border-radius:9px; padding:8px 14px; cursor:pointer; text-align:left; }}
.tabs button small {{ display:block; color:var(--muted); font-size:12px; }}
.tabs button[aria-selected="true"] {{ border-color:var(--ink); box-shadow:inset 0 -3px 0 var(--ink); }}
.toolbar {{ display:flex; gap:14px; flex-wrap:wrap; align-items:center; margin-bottom:10px; font-size:14px; }}
.tog {{ display:inline-flex; gap:6px; align-items:center; cursor:pointer; }}
.tog input {{ accent-color:var(--accent); }}
.legend {{ display:flex; gap:12px; flex-wrap:wrap; font-size:12.5px; color:var(--muted); }}
.legend span b {{ font-weight:600; }}
.cols {{ display:grid; grid-auto-flow:column; grid-auto-columns:minmax(440px, 1fr); gap:10px; overflow-x:auto;
  padding-bottom:6px; }}
.col {{ background:var(--panel); border:1px solid var(--line); border-top:4px solid var(--accent);
  border-radius:10px; min-width:0; display:flex; flex-direction:column; }}
.col header {{ display:flex; gap:8px; align-items:center; padding:8px 10px 2px; }}
.col .label {{ font-weight:650; }} .col .meta {{ margin-left:auto; color:var(--muted); font-size:12.5px; }}
.col .path {{ padding:0 10px 6px; color:var(--muted); font-size:12px; border-bottom:1px solid var(--line); }}
.col pre {{ margin:0; padding:8px 0; overflow:auto; max-height:78vh; background:var(--code-bg);
  border-radius:0 0 10px 10px; font-size:12.5px; line-height:1.55; }}
.col pre code {{ display:block; white-space:pre; font-size:inherit; }}
.ln {{ display:inline-block; width:3.2em; padding-right:.8em; text-align:right; color:var(--ln);
  user-select:none; }}
.pr {{ color:var(--pr); background:var(--pr-bg); }}
.lg {{ color:var(--lg); }} .cm {{ color:var(--cm); font-style:italic; }} .tg {{ color:var(--tg); }}
.ch {{ color:var(--ch); font-weight:600; }} .hd {{ color:var(--hd); font-weight:700; }}
.cl {{ color:var(--cl); }} .cd {{ color:var(--cd); }}
.col[hidden] {{ display:none; }}
footer {{ margin-top:36px; color:var(--muted); font-size:13px; }}
</style></head>
<body><main>
<h1>kreate syntax explorations</h1>
<p class="lede">Three designers explored the open questions in <code>goals.md</code> (namespaces, sigils, which ink
features to keep) in three deliberately different directions. Each design satisfies the goals as its designer read
them, and each translated the three design samples while keeping their behaviour. None has a compiler yet; all were
checked by hand against the ink originals.</p>

<h2>The three designs</h2>
<div class="cards">{''.join(cards)}</div>

<h2>The open questions, side by side</h2>
<div class="tablewrap"><table class="q">
<thead><tr><th></th>{''.join(f'<th class="d-{k}"><span class="badge">{k.upper()}</span> {esc(t.split(" · ")[1])}</th>' for k, t, _ in DESIGNS[1:])}</tr></thead>
<tbody>{''.join(qrows)}</tbody></table></div>

<h2>Size</h2>
<p class="lede">Lines per file, comments included. More lines is not worse by itself: closers and explicit structure
cost lines.</p>
<table class="counts"><thead><tr><th></th>{''.join(f'<th class="d-{k}"><span class="badge">{"ink" if k == "ink" else k.upper()}</span></th>' for k, _, _ in DESIGNS)}</tr></thead>
<tbody>{''.join(crow)}</tbody></table>

<h2>The stories, side by side</h2>
<div class="tabs" role="tablist">{''.join(tabs)}</div>
<div class="toolbar">{toggles}</div>
<div class="legend">
  <span><b class="pr">prose</b></span><span><b class="lg">{{inline logic}}</b></span>
  <span><b class="ch">choices</b></span><span><b class="hd">headers</b></span>
  <span><b class="cd">code</b></span><span><b class="tg">tags</b></span>
  <span><b class="cl">closers</b></span><span><b class="cm">comments</b></span>
  <span>· highlighting is approximate, by line kind</span>
</div>
{''.join(panels)}
<footer>Generated from <code>design/explorations/*/</code> and <code>design/*.ink</code>.</footer>
</main>
<script>
(function () {{
  var tabs = document.querySelectorAll('.tabs button');
  var panels = document.querySelectorAll('.panel');
  tabs.forEach(function (tab) {{
    tab.addEventListener('click', function () {{
      tabs.forEach(function (t) {{ t.setAttribute('aria-selected', t === tab ? 'true' : 'false'); }});
      panels.forEach(function (p) {{ p.hidden = p.dataset.story !== tab.dataset.story; }});
    }});
  }});
  document.querySelectorAll('[data-toggle]').forEach(function (box) {{
    box.addEventListener('change', function () {{
      document.querySelectorAll('.col[data-design="' + box.dataset.toggle + '"]').forEach(function (c) {{
        c.hidden = !box.checked;
      }});
    }});
  }});
}})();
</script>
</body></html>
"""

if T3:
    # T3 frame: theme variables, no page background, no banner, no vh.
    start = page.index(":root {")
    end = page.index("* {{ box-sizing".replace("{{", "{"))
    t3_vars = """:root {
  --bg:transparent; --panel:var(--card); --ink:var(--foreground); --muted:var(--muted-foreground);
  --line:var(--border); --code-bg:var(--code-background); --ln:var(--muted-foreground);
  --c-ink:var(--muted-foreground); --c-a:var(--chart-1); --c-b:var(--chart-2); --c-c:var(--chart-3);
  --pr:var(--foreground); --lg:var(--chart-5); --cm:var(--muted-foreground); --tg:var(--warning);
  --ch:var(--destructive); --hd:var(--info); --cl:var(--muted-foreground); --cd:var(--chart-4);
  --pr-bg:var(--secondary);
}
"""
    page = page[:start] + t3_vars + page[end:]
    page = page.replace("body { margin:0; background:var(--bg); color:var(--ink);", "body { margin:0; color:var(--ink);")
    page = page.replace("main { max-width:1800px; margin:0 auto; padding:28px 16px 64px; }", "main { padding:0 0 16px; }")
    page = page.replace("<h1>kreate syntax explorations</h1>\n", "")
    page = page.replace("max-height:78vh;", "max-height:640px;")
    page = page.replace("grid-auto-columns:minmax(440px, 1fr);", "grid-auto-columns:minmax(360px, 1fr);")
    page = page.replace("font-size:12.5px; line-height:1.55;", "font-size:11.5px; line-height:1.5;")
    page = page.replace("border-radius:10px", "border-radius:var(--radius)")
with open(OUT, "w", encoding="utf-8") as f:
    f.write(page)
print(OUT, len(page))
