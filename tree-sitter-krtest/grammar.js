/**
 * @file kreate's story tests, `tests/NAME.krtest`
 * @license MIT
 *
 * Follows design/spec.md §11.2 as `kreate test` reads it (kreate/src/kreate/krtest_read.zig):
 * one command a line, of which only the list of `expect options:` goes on after a comma.
 */

/// <reference types="tree-sitter-cli/dsl" />
// @ts-check

const NAME = /[A-Za-z_][A-Za-z0-9_]*/;

/** `rule { "," rule }` */
function commaSep1(rule) {
  return seq(rule, repeat(seq(",", rule)));
}

export default grammar({
  name: "krtest",

  word: $ => $.identifier,

  // A line's end ends its command, so it is no extra.
  extras: _ => [/[ \t\r]/],

  rules: {
    source_file: $ => seq(
      repeat(seq(optional($._line), $._newline)),
      optional($._line),
    ),

    _newline: _ => "\n",

    _line: $ => choice(
      $.comment,
      $.seed,
      $.level,
      $.start,
      $.send,
      $.set,
      $.seen,
      $.resume,
      $.language,
      $.data,
      $.pick,
      $.save,
      $.load,
      $.expect_line,
      $.expect_options,
      $.expect_var,
      $.expect_ended,
      $.expect_call,
      $.expect_render,
    ),

    // Only as a whole line: `//` within one is part of its text.
    comment: _ => token(seq("//", /[^\n]*/)),

    // ------------------------------------------------------------------ commands that act

    seed: $ => seq("seed", $.integer),
    level: $ => seq("level", optional(field("path", $.path))),
    start: $ => seq("start", field("path", $.path), optional($.settings)),
    send: $ => seq(
      "send",
      field("event", choice("talk", "near", "enter", "use", "happen")),
      "(",
      commaSep1(choice($.path, $.item, $.setting)),
      ")",
    ),
    set: $ => seq(
      "set",
      field("path", $.path),
      optional($.arguments),
      "=",
      field("value", $._value),
    ),
    seen: $ => seq("seen", field("path", $.path)),
    resume: _ => "resume",
    language: $ => seq("language", field("code", $.identifier)),
    data: $ => seq("data", field("path", $.path), field("file", $.string)),
    pick: $ => seq("pick", choice($.string, $.integer)),
    save: _ => "save",
    load: _ => "load",

    // ------------------------------------------------------------------ commands that check

    expect_line: $ => seq("expect", choice(
      $._printed,
      seq(
        field("speaker", $.path),
        ":",
        choice(seq("(", field("tone", $.identifier), ")", optional($._printed)), $._printed),
      ),
    )),
    _printed: $ => seq("|", optional($.text)),

    expect_options: $ => seq("expect", "options", ":", $.title, repeat(seq(
      ",",
      optional($._newline),
      $.title,
    ))),
    // `~` before one that is greyed.
    title: $ => seq(optional("~"), $.string),

    expect_var: $ => seq("expect", "var", field("path", $.path), "==", field("value", $._value)),
    expect_ended: _ => seq("expect", "ended"),
    expect_call: $ => seq(
      "expect",
      choice("call", "wait"),
      field("routine", $.path),
      $.arguments,
    ),
    expect_render: $ => seq(
      "expect",
      "render",
      field("path", $.path),
      optional($.settings),
      $._printed,
    ),

    // ------------------------------------------------------------------ names and values

    settings: $ => seq("(", optional(commaSep1($.setting)), ")"),
    setting: $ => seq(field("name", $.identifier), "=", field("value", $._value)),
    arguments: $ => seq("(", optional(commaSep1($._value)), ")"),

    path: $ => seq($.identifier, repeat(seq(token.immediate("."), $._part))),
    _part: $ => alias(token.immediate(NAME), $.identifier),
    identifier: _ => NAME,

    _value: $ => choice($.integer, $.decimal, $.boolean, $.string, $.set_value),
    boolean: _ => choice("true", "false"),
    set_value: $ => choice(seq("[", "]"), seq($.item, repeat(seq("+", $.item)))),
    item: _ => token(seq(".", NAME)),
    integer: _ => /-?[0-9]+/,
    decimal: _ => /-?[0-9]+\.[0-9]+/,

    string: $ => seq(
      '"',
      repeat(choice(token.immediate(/[^"\\\n]+/), $.escape_sequence)),
      token.immediate('"'),
    ),
    escape_sequence: _ => token.immediate(/\\["\\]/),

    // To the end of the line, without the spaces there.
    text: _ => /[^ \t\r\n]([^\n]*[^ \t\r\n])?/,
  },
});
