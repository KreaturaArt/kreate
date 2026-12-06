/**
 * @file kreate dialogue language
 * @license MIT
 *
 * Follows design/spec.md: lexical structure (§2) and grammar (§14). Where the grammar is
 * looser than the spec, so that a half-written file still parses, the README lists it.
 */

/// <reference types="tree-sitter-cli/dsl" />
// @ts-check

// spec §2.5: reserved everywhere; `@"word"` escapes them.
const KEYWORDS = [
  // structure
  "area", "card", "end", "do", "say", "with", "needs", "wants", "ask",
  // declarations
  "const", "var", "function", "routine", "extern", "enum", "character", "actor",
  // dispatch
  "on", "bark",
  // how often
  "once", "again", "side",
  // rows
  "if", "else", "also", "go", "finish",
  // conditions
  "and", "or", "not", "has", "lacks",
];

// spec §6.1, loosest to tightest.
const PREC = {
  or: 1,
  and: 2,
  not: 3,
  compare: 4,
  sum: 5,
  product: 6,
  negate: 7,
};

const NAME = /[A-Za-z_][A-Za-z0-9_]*/;
const ESCAPED_NAME = /@"[^"\n]*"/;

/**
 * `end` and the block's word. Where the closer is missing, the scanner emits a zero-width
 * `unclosed_block` before the first word that can't go on in the block (an `end` of another
 * block, a new card, a declaration, the end of the file), so the rest of the file still
 * parses. Like `unclosed_inline`, it marks an error; nothing closes a block silently.
 */
function closer($, word) {
  return choice(seq("end", word), alias($[`_unclosed_${word}`], $.unclosed_block));
}

/** `rule { "," rule }` */
function commaSep1(rule) {
  return seq(rule, repeat(seq(",", rule)));
}

export default grammar({
  name: "kreate",

  word: $ => $.identifier,

  reserved: {
    global: _ => KEYWORDS,
  },

  extras: $ => [/[ \t\r\n]/, $.comment],

  externals: $ => [
    $.comment,
    $.text_fragment,
    $.choice_fragment,
    $.escape_sequence,
    $.glue,
    $.unclosed_inline,
    $._unclosed_function,
    $._unclosed_routine,
    $._unclosed_area,
    $._unclosed_character,
    $._unclosed_card,
    $._unclosed_ask,
    // Never in a rule: valid only while the parser recovers from an error.
    $._error_sentinel,
  ],

  supertypes: $ => [$._expression, $._declaration, $._row],

  conflicts: _ => [],

  rules: {
    // story = { TAG | NOTE } { top }
    source_file: $ => seq(
      repeat(choice($.tag, $.note)),
      repeat($._declaration),
    ),

    _declaration: $ => choice(
      $.var_declaration,
      $.const_declaration,
      $.enum_declaration,
      $.function_declaration,
      $.routine_declaration,
      $.extern_routine,
      $.area,
      $.character,
      $.prop,
      $.answer,
    ),

    // ------------------------------------------------------------------ names and tokens

    identifier: _ => NAME,
    escaped_identifier: _ => ESCAPED_NAME,
    _name: $ => choice($.identifier, $.escaped_identifier),

    dot_name: _ => token(seq(".", choice(NAME, ESCAPED_NAME))),
    builtin: _ => token(seq("@", NAME)),

    note: _ => token(seq("///", optional(/[^/\n][^\n]*/))),

    _end_function: $ => closer($, "function"),
    _end_routine: $ => closer($, "routine"),
    _end_area: $ => closer($, "area"),
    _end_character: $ => closer($, "character"),
    _end_card: $ => closer($, "card"),
    _end_ask: $ => closer($, "ask"),

    // ------------------------------------------------------------------ declarations

    var_declaration: $ => seq("var", field("name", $._name), "=", field("value", $._expression)),

    const_declaration: $ => seq(
      "const", field("name", $._name), "=", field("value", $._expression),
    ),

    enum_declaration: $ => seq(
      "enum", field("name", $._name), ":", commaSep1($.enum_item),
    ),

    enum_item: $ => seq(
      field("name", $.dot_name),
      optional(seq("=", field("value", $._enum_value))),
    ),

    _enum_value: $ => choice($.integer, alias($._negative_integer, $.unary_expression)),
    _negative_integer: $ => seq("-", $.integer),

    function_declaration: $ => seq(
      "function",
      field("name", $._name),
      optional(field("parameters", $.parameters)),
      choice(
        seq("=", field("value", $._value)),
        seq(field("table", $.function_table), $._end_function),
      ),
    ),

    function_table: $ => seq(
      $.table_arm,
      repeat(seq("else", $.table_arm)),
      "else", ":", field("default", $._value),
    ),

    table_arm: $ => seq("if", field("condition", $._expression), ":", field("value", $._value)),

    // A function's value: an expression, or a text line with its notes.
    _value: $ => choice($._expression, $.text_value),
    text_value: $ => seq($.prose, repeat($.note)),

    parameters: $ => seq("(", optional(commaSep1($._name)), ")"),

    routine_declaration: $ => seq(
      "routine",
      field("name", $._name),
      optional(field("parameters", $.parameters)),
      repeat($._routine_row),
      $._end_routine,
    ),

    // The header alone has no fallback. A row start after it opens a body (spec §4.5.5).
    extern_routine: $ => seq(
      "extern", "routine",
      field("name", $._name),
      optional(field("parameters", $.parameters)),
      repeat($.note),
      optional(seq(
        alias($._routine_body, $.body),
        $._end_routine,
      ),
    )),

    _routine_body: $ => seq($._routine_first_row, repeat($._routine_row)),

    // No ask in a routine (spec §5.8.1).
    _routine_row: $ => choice($._simple_row, $.if_group, $.variation_group),
    _routine_first_row: $ => choice(
      $._simple_row_no_note, $.if_group, $.variation_group,
    ),

    area: $ => seq(
      "area",
      field("name", $._name),
      optional(field("bark", "bark")),
      optional(field("order", $.builtin)),
      repeat($.var_declaration),
      repeat($.card),
      $._end_area,
    ),

    character: $ => seq(
      "character",
      field("name", $._name),
      field("display_name", $.prose),
      repeat(choice($.tag, $.note)),
      optional($.actor_handle),
      repeat(choice($.var_declaration, $.answer)),
      repeat($.card),
      $._end_character,
    ),

    actor_handle: $ => seq("actor", field("handle", $.string)),

    prop: $ => seq("actor", field("name", $._name), field("handle", $.string)),

    answer: $ => seq(
      "on",
      field("event", $.identifier),
      optional(seq("(", field("key", $.answer_key), ")")),
      ":",
      field("target", $.path),
      repeat(seq("or", field("target", $.path))),
    ),

    answer_key: $ => choice(
      seq($.path, optional(seq(",", $.item))),
      $.item,
    ),

    // ------------------------------------------------------------------ cards and options

    card: $ => seq(
      "card",
      field("name", $._name),
      optional(field("word", $.card_word)),
      repeat(choice($.needs_line, $._row)),
      repeat(choice($.option, $.join)),
      $._end_card,
    ),

    card_word: _ => choice("once", "again", seq("side", optional("again"))),

    needs_line: $ => seq("needs", field("condition", $._expression)),
    wants_line: $ => seq("wants", field("condition", $._expression)),

    join: $ => seq("with", commaSep1(field("card", $.path))),

    option: $ => seq(
      field("kind", choice("do", "say")),
      optional(field("name", $._name)),
      optional(field("lifetime", choice("once", "again"))),
      optional(field("title", $.prompt)),
      repeat(choice($.needs_line, $.wants_line, $.refusal, $._row)),
    ),

    // Only right after the needs and wants lines; the linter checks the order.
    refusal: $ => seq("else", ":", $._branch),

    // ------------------------------------------------------------------ rows

    _row: $ => choice($._simple_row, $.if_group, $.variation_group, $.ask),

    _simple_row: $ => choice($.note, $._simple_row_no_note),

    _simple_row_no_note: $ => choice(
      $.prose,
      $.tag,
      $.assignment,
      $.change,
      $.call,
      $.spoken_line,
      $.builtin_call,
      $.go,
      $.finish,
    ),

    assignment: $ => seq(field("target", $.path), "=", field("value", $._expression)),

    // `x + v`, `x - v`: v is one product (spec §5.3.2).
    change: $ => seq(
      field("target", $.path),
      field("operator", choice("+", "-")),
      field("value", $._product_operand),
    ),

    spoken_line: $ => seq(
      field("speaker", $.path),
      ":",
      optional(seq("(", field("cue", $._name), ")")),
      field("text", $.prose),
    ),

    go: $ => seq(
      "go",
      field("target", $.path),
      optional(seq("(", commaSep1($.setting), ")")),
    ),

    setting: $ => seq(field("name", $._name), "=", field("value", $._expression)),

    finish: _ => "finish",

    // prec.right: an `else` after a branch goes on with the group. In an option it could
    // also start a refusal, but a refusal stands only right after the wants lines.
    if_group: $ => prec.right(seq(
      $.if_branch,
      repeat($.else_if_branch),
      optional($.else_branch),
    )),

    if_branch: $ => seq("if", field("condition", $._expression), ":", $._branch),
    else_if_branch: $ => seq("else", "if", field("condition", $._expression), ":", $._branch),
    else_branch: $ => seq("else", ":", $._branch),

    // prec.right: as `if_group`, an `else` goes on with the group.
    variation_group: $ => prec.right(seq(
      field("kind", $.builtin), ":", $._branch,
      repeat($.else_branch),
    )),

    // One row, its tags and notes, and up to three `also:` rows (spec §5.6).
    _branch: $ => seq($._branch_row, repeat($.also_row)),

    also_row: $ => seq("also", ":", $._branch_row),

    // prec.right: the tags and notes after a branch's row belong to it (spec §5.1.2), and
    // a branch can end the routine or card the next note would belong to.
    _branch_row: $ => prec.right(seq(
      choice(
        $.prose,
        $.tag,
        $.assignment,
        $.change,
        $.call,
        $.spoken_line,
        $.builtin_call,
        $.go,
        $.finish,
      ),
      repeat(choice($.tag, $.note)),
    )),

    ask: $ => seq("ask", repeat1($.option), $._end_ask),

    // ------------------------------------------------------------------ line tokens

    prose: $ => seq("|", optional($._line_text)),
    prompt: $ => seq("?", optional($._line_text)),
    tag: $ => seq("#", optional($._line_text)),

    _line_text: $ => choice(
      seq(repeat1($._text_piece), optional($.glue)),
      $.glue,
    ),

    _text_piece: $ => choice($.text_fragment, $.escape_sequence, $._inline),

    _inline: $ => choice($.inline_expression, $.inline_if, $.inline_form),

    _inline_close: $ => choice("}", $.unclosed_inline),

    inline_expression: $ => seq("{", field("value", $._expression), $._inline_close),

    inline_if: $ => seq(
      "{", "if", field("condition", $._expression), ":", optional($.choices), $._inline_close,
    ),

    inline_form: $ => seq(
      "{",
      field("kind", $.builtin),
      optional(field("arguments", $.arguments)),
      ":",
      optional($.choices),
      $._inline_close,
    ),

    // Text choices, separated by `/`; any of them may be empty (`{if c: / b}`).
    choices: $ => choice(
      seq($.choice, repeat(seq("/", optional($.choice)))),
      repeat1(seq("/", optional($.choice))),
    ),

    choice: $ => repeat1(choice($.choice_fragment, $.escape_sequence, $._inline)),

    // ------------------------------------------------------------------ expressions

    _expression: $ => choice(
      $.binary_expression,
      $.not_expression,
      $.comparison,
      $._arithmetic,
    ),

    // Operands of comparisons and of `not`-free arithmetic.
    _arithmetic: $ => choice($.arithmetic_expression, $.unary_expression, $._primary),

    _product_operand: $ => choice(
      alias($._product, $.arithmetic_expression),
      $.unary_expression,
      $._primary,
    ),

    binary_expression: $ => choice(
      prec.left(PREC.or, seq(
        field("left", $._expression), field("operator", "or"), field("right", $._expression),
      )),
      prec.left(PREC.and, seq(
        field("left", $._expression), field("operator", "and"), field("right", $._expression),
      )),
    ),

    not_expression: $ => prec(PREC.not, seq(
      "not",
      field("operand", choice($.not_expression, $.comparison, $._arithmetic)),
    )),

    // Non-associative: `a < b < c` is an error (spec §6.1).
    comparison: $ => prec(PREC.compare, seq(
      field("left", $._arithmetic),
      field("operator", choice("==", "!=", "<", "<=", ">", ">=", "has", "lacks")),
      field("right", $._arithmetic),
    )),

    arithmetic_expression: $ => choice(
      prec.left(PREC.sum, seq(
        field("left", $._arithmetic),
        field("operator", choice("+", "-")),
        field("right", $._arithmetic),
      )),
      $._product,
    ),

    _product: $ => prec.left(PREC.product, seq(
      field("left", $._arithmetic),
      field("operator", choice("*", "/")),
      field("right", $._arithmetic),
    )),

    unary_expression: $ => prec(PREC.negate, seq(
      field("operator", "-"),
      field("operand", choice($.unary_expression, $._primary)),
    )),

    _primary: $ => choice(
      $.integer,
      $.decimal,
      $.string,
      $.boolean,
      $.item,
      $.set,
      $.parenthesized_expression,
      $.path,
      $.call,
      $.builtin_call,
    ),

    integer: _ => /[0-9]+/,
    decimal: _ => /[0-9]+\.[0-9]+/,
    string: _ => token(seq('"', repeat(choice(/[^"\\\n]/, /\\["\\]/)), '"')),
    boolean: _ => choice("true", "false"),

    // `.x`, `.Enum`, `.Enum.x`
    item: $ => seq($.dot_name, optional($.dot_name)),

    set: $ => seq("[", optional(commaSep1($._expression)), "]"),

    parenthesized_expression: $ => seq("(", $._expression, ")"),

    path: $ => seq($._name, repeat($.dot_name)),

    call: $ => seq(field("function", $.path), field("arguments", $.arguments)),

    builtin_call: $ => seq(field("name", $.builtin), field("arguments", $.arguments)),

    arguments: $ => seq("(", optional(commaSep1($._expression)), ")"),
  },
});
