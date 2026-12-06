// External scanner for kreate.
//
// It is stateless: every decision comes from the input and from `valid_symbols`, the tokens
// the parser accepts at this point (goals.md §1.5: no modes, no flags). Serialization writes
// nothing.
//
// Tokens:
// - COMMENT: `//` to the end of the line. `//!` is reserved and never a comment (spec §2.2);
//   `///` followed by anything but `/` is a note, lexed by the grammar.
// - TEXT_FRAGMENT: literal text of a PROSE, PROMPT or TAG line (spec §2.3), up to `{`, `}`,
//   `\` or the end of the line.
// - CHOICE_FRAGMENT: literal text of a choice in an inline form; also stops at `/`.
// - ESCAPE_SEQUENCE: `\{`, `\}`, `\\`, `\/`.
// - GLUE: a `\` as the last byte of the line.
// - UNCLOSED_INLINE: zero width, at the end of a line where inline logic could close. It keeps
//   an unclosed `{` from reading the next lines as code (spec §2.3.4: inline logic can't cross
//   the end of its line).
//
// - UNCLOSED_FUNCTION … UNCLOSED_ASK: zero width, where a block's closer is missing: before a
//   word that can't go on in that block (another block's `end`, a new card, a declaration,
//   the end of the file). The grammar accepts it in place of the closer and names it
//   `unclosed_block`; it marks an error, so the rest of the file still parses.
//
// A line break is never part of text: there the scanner stops looking for text and skips to
// the next token, so a comment on a later line is still found.

#include "tree_sitter/parser.h"

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>

enum TokenType {
    COMMENT,
    TEXT_FRAGMENT,
    CHOICE_FRAGMENT,
    ESCAPE_SEQUENCE,
    GLUE,
    UNCLOSED_INLINE,
    UNCLOSED_FUNCTION,
    UNCLOSED_ROUTINE,
    UNCLOSED_AREA,
    UNCLOSED_CHARACTER,
    UNCLOSED_CARD,
    UNCLOSED_ASK,
    ERROR_SENTINEL,
};

enum { block_kind_count = UNCLOSED_ASK - UNCLOSED_FUNCTION + 1 };

// The block words, in the order of the UNCLOSED_* tokens.
static const char *const block_words[block_kind_count] = {
    "function", "routine", "area", "character", "card", "ask",
};

// Keywords that open a declaration at folder scope: they can't go on in any block.
static const char *const declaration_words[] = {
    "const", "enum", "function", "routine", "extern", "area", "character",
};
enum { declaration_word_count = sizeof(declaration_words) / sizeof(declaration_words[0]) };

// The longest keyword is `character`; a longer word is no keyword.
enum { word_bytes_max = 16 };

// spec §13.1: a line token holds at most 1024 bytes.
enum { line_token_bytes_max = 1024 };

static bool is_line_end(const TSLexer *lexer) {
    return lexer->eof(lexer) || lexer->lookahead == '\n' || lexer->lookahead == '\r';
}

static bool is_space(int32_t character) { return character == ' ' || character == '\t'; }

static void advance(TSLexer *lexer) {
    assert(!lexer->eof(lexer));
    lexer->advance(lexer, false);
}

static void skip_spaces(TSLexer *lexer) {
    uint32_t bytes_skipped = 0;
    while (is_space(lexer->lookahead) && bytes_skipped < line_token_bytes_max) {
        lexer->advance(lexer, true);
        bytes_skipped += 1;
    }
    assert(bytes_skipped <= line_token_bytes_max);
}

// Skips spaces and line breaks. Bounded: a file holds at most 1 MiB (spec §13.1).
static void skip_whitespace(TSLexer *lexer) {
    uint32_t bytes_skipped = 0;
    const uint32_t file_bytes_max = 1024 * 1024;
    while ((is_space(lexer->lookahead) || lexer->lookahead == '\n' ||
            lexer->lookahead == '\r') &&
           bytes_skipped < file_bytes_max) {
        lexer->advance(lexer, true);
        bytes_skipped += 1;
    }
    assert(bytes_skipped <= file_bytes_max);
}

// Consumes the rest of the line, without the line break. Fails past the token limit.
static bool advance_to_line_end(TSLexer *lexer, uint32_t bytes_read) {
    assert(bytes_read <= line_token_bytes_max);
    while (!is_line_end(lexer)) {
        if (bytes_read >= line_token_bytes_max) return false;
        advance(lexer);
        bytes_read += 1;
    }
    assert(is_line_end(lexer));
    return true;
}

// After the first `/`: `//` starts a comment, `////` and longer too; `///` plus anything
// else is a note (the grammar's token), and `//!` is reserved.
static bool scan_comment(TSLexer *lexer) {
    assert(lexer->lookahead == '/');
    advance(lexer);
    if (lexer->lookahead != '/') return false;
    advance(lexer);
    if (lexer->lookahead == '!') return false;
    uint32_t bytes_read = 2;
    if (lexer->lookahead == '/') {
        advance(lexer);
        if (lexer->lookahead != '/') return false;
        bytes_read = 3;
    }
    lexer->result_symbol = COMMENT;
    return advance_to_line_end(lexer, bytes_read);
}

// At a `\`: an escape, glue at the end of the line, or nothing (an error for the parser).
static bool scan_backslash(TSLexer *lexer, const bool *valid_symbols) {
    assert(lexer->lookahead == '\\');
    advance(lexer);
    if (is_line_end(lexer) || lexer->lookahead == '\r') {
        if (!valid_symbols[GLUE]) return false;
        lexer->result_symbol = GLUE;
        lexer->mark_end(lexer);
        return true;
    }
    const int32_t escaped = lexer->lookahead;
    if (escaped != '{' && escaped != '}' && escaped != '\\' && escaped != '/') return false;
    if (!valid_symbols[ESCAPE_SEQUENCE]) return false;
    advance(lexer);
    lexer->result_symbol = ESCAPE_SEQUENCE;
    lexer->mark_end(lexer);
    return true;
}

// Literal text up to a special byte. In a choice, `/` is special too.
static bool scan_text(TSLexer *lexer, bool in_choice) {
    uint32_t bytes_read = 0;
    while (!is_line_end(lexer) && bytes_read < line_token_bytes_max) {
        const int32_t character = lexer->lookahead;
        if (character == '{' || character == '}' || character == '\\') break;
        if (in_choice && character == '/') break;
        advance(lexer);
        bytes_read += 1;
    }
    assert(bytes_read <= line_token_bytes_max);
    if (bytes_read == 0) return false;
    lexer->result_symbol = in_choice ? CHOICE_FRAGMENT : TEXT_FRAGMENT;
    lexer->mark_end(lexer);
    return true;
}

// Reads a word ([A-Za-z0-9_]) into `word`, NUL-terminated. Returns its length; a word too
// long to be a keyword reads as empty.
static uint32_t read_word(TSLexer *lexer, char word[word_bytes_max + 1]) {
    uint32_t length = 0;
    while (length <= word_bytes_max) {
        const int32_t character = lexer->lookahead;
        const bool is_word_byte = (character >= 'a' && character <= 'z') ||
                                  (character >= 'A' && character <= 'Z') ||
                                  (character >= '0' && character <= '9') || character == '_';
        if (!is_word_byte) break;
        if (length == word_bytes_max) return 0;
        word[length] = (char)character;
        length += 1;
        advance(lexer);
    }
    assert(length <= word_bytes_max);
    word[length] = '\0';
    return length;
}

static bool word_equals(const char *word, const char *keyword) {
    assert(word != NULL);
    assert(keyword != NULL);
    return strcmp(word, keyword) == 0;
}

static bool is_declaration_word(const char *word) {
    for (uint32_t index = 0; index < declaration_word_count; index += 1) {
        if (word_equals(word, declaration_words[index])) return true;
    }
    return false;
}

// Whether `word` can't go on inside an open block of `kind` (spec §14.3, §14.4).
static bool ends_block(uint32_t kind, const char *word) {
    assert(kind < block_kind_count);
    if (is_declaration_word(word)) return true;
    const uint32_t area = UNCLOSED_AREA - UNCLOSED_FUNCTION;
    const uint32_t character = UNCLOSED_CHARACTER - UNCLOSED_FUNCTION;
    if (kind == character) return false;  // var, on, actor and card go on in a character
    const bool outer = word_equals(word, "on") || word_equals(word, "actor");
    if (kind == area) return outer;  // var and card go on in an area
    return outer || word_equals(word, "var") || word_equals(word, "card");
}

// Emits the zero-width UNCLOSED_* token of the innermost open block whose closer is missing.
// The lexer stands at the next token, after whitespace and comments.
static bool scan_unclosed_block(TSLexer *lexer, const bool *valid_symbols) {
    uint32_t kind = block_kind_count;
    for (uint32_t index = 0; index < block_kind_count; index += 1) {
        if (valid_symbols[UNCLOSED_FUNCTION + index]) {
            kind = index;
            break;
        }
    }
    if (kind == block_kind_count) return false;
    lexer->mark_end(lexer);
    lexer->result_symbol = UNCLOSED_FUNCTION + kind;
    if (lexer->eof(lexer)) return true;

    char word[word_bytes_max + 1];
    if (read_word(lexer, word) == 0) return false;
    if (!word_equals(word, "end")) return ends_block(kind, word);

    skip_whitespace(lexer);
    char closed[word_bytes_max + 1];
    if (read_word(lexer, closed) == 0) return false;
    if (word_equals(closed, block_words[kind])) return false;
    for (uint32_t index = 0; index < block_kind_count; index += 1) {
        if (word_equals(closed, block_words[index])) return true;
    }
    return false;
}

void *tree_sitter_kreate_external_scanner_create(void) { return NULL; }

void tree_sitter_kreate_external_scanner_destroy(void *payload) { assert(payload == NULL); }

unsigned tree_sitter_kreate_external_scanner_serialize(void *payload, char *buffer) {
    assert(payload == NULL);
    assert(buffer != NULL);
    return 0;
}

void tree_sitter_kreate_external_scanner_deserialize(void *payload, const char *buffer,
                                                      unsigned length) {
    assert(payload == NULL);
    assert(length == 0 || buffer != NULL);
}

bool tree_sitter_kreate_external_scanner_scan(void *payload, TSLexer *lexer,
                                              const bool *valid_symbols) {
    assert(payload == NULL);
    assert(valid_symbols != NULL);
    const bool recovering = valid_symbols[ERROR_SENTINEL];
    const bool in_choice = valid_symbols[CHOICE_FRAGMENT];
    const bool in_text = valid_symbols[TEXT_FRAGMENT] || in_choice;

    skip_spaces(lexer);
    if (in_text && !recovering && !is_line_end(lexer)) {
        if (lexer->lookahead == '\\') return scan_backslash(lexer, valid_symbols);
        if (scan_text(lexer, in_choice)) return true;
        return false;
    }
    if (valid_symbols[UNCLOSED_INLINE] && !recovering && is_line_end(lexer)) {
        lexer->result_symbol = UNCLOSED_INLINE;
        lexer->mark_end(lexer);
        return true;
    }
    skip_whitespace(lexer);
    if (valid_symbols[COMMENT] && lexer->lookahead == '/') return scan_comment(lexer);
    if (recovering) return false;
    return scan_unclosed_block(lexer, valid_symbols);
}
