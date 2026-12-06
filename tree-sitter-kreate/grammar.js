/**
 * @file kreate dialogue language
 * @license MIT
 */

/// <reference types="tree-sitter-cli/dsl" />
// @ts-check

export default grammar({
  name: "kreate",

  extras: $ => [/[ \t\r\n]/, $.comment],

  externals: $ => [$.comment],

  rules: {
    source_file: $ => repeat($.note),

    note: _ => token(seq("///", optional(/[^/\n][^\n]*/))),
  },
});
