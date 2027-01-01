# Ziggy's grammars

The colours of a story's data and its schemas. The tree-sitter parsers are those of the Ziggy
that kreate pins, KreaturaArt's [fork](https://github.com/KreaturaArt/ziggy) (spec decision 85):
its package has them as the modules `tree-sitter-ziggy` and `tree-sitter-ziggy-schema`, and
`build.zig` takes them through kreate's own dependency, so the plugin and kreate's language
server always read the same Ziggy. Before that fork, this folder held copies of the parsers, as
Ziggy's v0.3.0 package left them out.

The queries, `data.scm` and `schema.scm`, are kreate's own: fizzy's text editor knows no capture
within another and no predicate. `grammars.zig` pairs each parser with its queries.
