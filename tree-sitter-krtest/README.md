# tree-sitter-krtest

A [tree-sitter](https://tree-sitter.github.io/) grammar for kreate's story tests,
`tests/NAME.krtest` ([design/spec.md §11.2](../design/spec.md)), apart from that of the scripts,
[tree-sitter-kreate](../tree-sitter-kreate/README.md), as a story test is a tool file and not part
of the language.

It reads one command a line, as `kreate test` does, so a command that doesn't read leaves the
others alone. The list of `expect options:` goes on after a comma. A line of a speaker who is
called `render`, `call`, `wait`, `var` or `ended` is an error here.

`queries/highlights.scm` follows the rules of the other grammar's: no predicates, leaf captures,
and no colour for the text that a reader sees. The [fizzy plugin](../fizzy-kreate/README.md)
colours story tests with it.

The Zig module `tree-sitter-krtest` has `language()` and the query. It brings no tree-sitter
runtime: the application has one.

```sh
mise //tree-sitter-krtest:generate   # after a change of grammar.js
mise //tree-sitter-krtest:ci         # the corpus, every story test of the samples, and the build
```
