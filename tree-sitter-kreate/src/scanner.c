// External scanner for kreate.
//
// Its one byte of state is the number of inline forms (`{ … }`) open on the current line. With
// it, an inline form ends at its line wherever the line ends inside it (spec §2.3.4), even in
// the middle of an expression. Every other decision comes from the input and from
// `valid_symbols`, the tokens the parser accepts at this point. The state changes only when a
// token is emitted: tree-sitter restores the state of the last token before each scan.
//
// Tokens:
// - COMMENT: `//` to the end of the line. `//!` is reserved and never a comment (spec §2.2);
//   `///` followed by anything but `/` is a note, lexed by the grammar. Inside inline code,
//   `//` is no comment either (spec §2.3.4): the parser sees an error.
// - TEXT_FRAGMENT: literal text of a PROSE, PROMPT or TAG line (spec §2.3), up to `{`, `}`,
//   `\`, a control byte or the end of the line; trailing spaces at the line end are left out.
// - CHOICE_FRAGMENT: literal text of a choice in an inline form; also stops at `/`.
// - ESCAPE_SEQUENCE: `\{`, `\}`, `\\`, `\/`.
// - GLUE: a `\` followed by nothing but spaces up to the end of the line (spec §2.3.3).
// - UNCLOSED_INLINE: zero width, at the end of a line where an inline form is still open.
// - UNCLOSED_FUNCTION … UNCLOSED_ASK: zero width, where a block's closer is missing: before a
//   word that can't go on in that block (another block's `end`, a new card, a declaration,
//   the end of the file). The grammar accepts it in place of the closer and names it
//   `unclosed_block`; it marks an error, so the rest of the file still parses.
// - UNCLOSED_STRING: a `"` whose line ends before the closing `"`, up to the line end. The
//   grammar accepts it as a value, so the next line stays a row of its own (spec §2.1.5); a
//   closed string is the grammar's own token.
// - INLINE_OPEN, INLINE_CLOSE: `{` and `}` of inline logic. The scanner reads them so that a
//   `{` is only ever read within a text line, never after a line break, and to count them.
//
// A line ends at `\n`, at `\r\n`, or at the end of the file. A `\r` before anything else is
// emitted as BARE_CARRIAGE_RETURN, a token no rule accepts, so the parser reports an error
// (spec §2.1.2); tree-sitter's own lexer would skip it as the start of a `\r\n`. Tabs and
// other control bytes end a text fragment, so inside line tokens they are errors too
// (spec §2.1.4).

#include "tree_sitter/alloc.h"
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
    INLINE_OPEN,
    INLINE_CLOSE,
    BARE_CARRIAGE_RETURN,
    UNCLOSED_STRING,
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

// spec §13.1: a line token holds at most 1024 bytes. The scanner splits longer text into
// fragments and leaves the limit to the linker; this only bounds a fragment.
enum { line_token_bytes_max = 1024 };

// spec §13.1: a file holds at most 1 MiB. Bounds every loop that may run to the end of a line.
enum { file_bytes_max = 1024 * 1024 };

// Inline forms open on one line. The spec allows 3 (§13.1); the scanner counts further, up to
// this, so deeper nesting still parses and the linker reports it.
enum { inline_depth_max = 255 };

typedef struct {
    uint8_t inline_depth;
} Scanner;

typedef enum { LINE_GOES_ON, LINE_ENDS, LINE_BARE_CR } LineEnd;

static void advance(TSLexer *lexer) {
    assert(!lexer->eof(lexer));
    lexer->advance(lexer, false);
}

static bool is_control(int32_t character) {
    return (character >= 0 && character < 0x20) || character == 0x7f;
}

// Whether the line ends here. At a `\r`, it is read to see whether `\n` follows; callers mark
// the end of their token before.
static LineEnd line_end(TSLexer *lexer) {
    if (lexer->eof(lexer) || lexer->lookahead == '\n') return LINE_ENDS;
    if (lexer->lookahead != '\r') return LINE_GOES_ON;
    advance(lexer);
    return lexer->lookahead == '\n' ? LINE_ENDS : LINE_BARE_CR;
}

// Skips spaces, and tabs where they only separate tokens (`tabs`).
static void skip_spaces(TSLexer *lexer, bool tabs) {
    uint32_t bytes_skipped = 0;
    while (bytes_skipped < file_bytes_max) {
        const bool space = lexer->lookahead == ' ' || (tabs && lexer->lookahead == '\t');
        if (!space) break;
        lexer->advance(lexer, true);
        bytes_skipped += 1;
    }
    assert(bytes_skipped <= file_bytes_max);
}

// Skips spaces, tabs and line ends. Stops at a bare `\r` and reports it.
static bool skip_whitespace(TSLexer *lexer) {
    uint32_t bytes_skipped = 0;
    while (bytes_skipped < file_bytes_max) {
        const int32_t character = lexer->lookahead;
        if (character == ' ' || character == '\t' || character == '\n') {
            lexer->advance(lexer, true);
        } else if (character == '\r') {
            lexer->advance(lexer, true);
            if (lexer->lookahead != '\n') return false;
        } else {
            break;
        }
        bytes_skipped += 1;
    }
    assert(bytes_skipped <= file_bytes_max);
    return true;
}

// Consumes the rest of a comment's line, without the line break. A control byte is an error.
static bool advance_to_line_end(TSLexer *lexer) {
    uint32_t bytes_read = 0;
    while (bytes_read < file_bytes_max) {
        if (lexer->eof(lexer) || lexer->lookahead == '\n' || lexer->lookahead == '\r') break;
        if (is_control(lexer->lookahead)) return false;
        advance(lexer);
        bytes_read += 1;
    }
    lexer->mark_end(lexer);
    assert(bytes_read <= file_bytes_max);
    // A `\r` must start a `\r\n`.
    if (lexer->lookahead == '\r') return line_end(lexer) == LINE_ENDS;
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
    if (lexer->lookahead == '/') {
        advance(lexer);
        if (lexer->lookahead != '/') return false;
    }
    lexer->result_symbol = COMMENT;
    return advance_to_line_end(lexer);
}

// At a `\`: an escape, glue (only spaces follow up to the line end), or nothing, an error.
static bool scan_backslash(TSLexer *lexer, const bool *valid_symbols) {
    assert(lexer->lookahead == '\\');
    advance(lexer);
    lexer->mark_end(lexer);
    const int32_t escaped = lexer->lookahead;
    if (escaped == '{' || escaped == '}' || escaped == '\\' || escaped == '/') {
        if (!valid_symbols[ESCAPE_SEQUENCE]) return false;
        advance(lexer);
        lexer->mark_end(lexer);
        lexer->result_symbol = ESCAPE_SEQUENCE;
        return true;
    }
    skip_spaces(lexer, false);
    if (line_end(lexer) != LINE_ENDS || !valid_symbols[GLUE]) return false;
    lexer->result_symbol = GLUE;
    return true;
}

// Literal text up to a special byte, a control byte or the line end. In a choice, `/` is
// special too. Trailing spaces at the line end, and at the end of a choice, are left out.
static bool scan_text(TSLexer *lexer, bool in_choice) {
    uint32_t bytes_read = 0;
    bool marked = false;
    while (bytes_read < line_token_bytes_max) {
        const int32_t character = lexer->lookahead;
        if (lexer->eof(lexer) || character == '\n' || character == '\r') break;
        const bool special = character == '{' || character == '}' || character == '\\' ||
                             (in_choice && character == '/') || is_control(character);
        if (special) {
            // Spaces before `{`, `\` or a control byte belong to the text; a choice is trimmed
            // at both ends (spec §6.2.2), so spaces before its `/` or `}` don't.
            const bool trims = in_choice && (character == '/' || character == '}');
            if (bytes_read > 0 && !trims) {
                lexer->mark_end(lexer);
                marked = true;
            }
            break;
        }
        advance(lexer);
        bytes_read += 1;
        if (character != ' ') {
            lexer->mark_end(lexer);
            marked = true;
        }
    }
    assert(bytes_read <= line_token_bytes_max);
    if (!marked) return false;
    lexer->result_symbol = in_choice ? CHOICE_FRAGMENT : TEXT_FRAGMENT;
    return true;
}

static bool scan_inline_open(Scanner *scanner, TSLexer *lexer) {
    assert(lexer->lookahead == '{');
    advance(lexer);
    lexer->mark_end(lexer);
    lexer->result_symbol = INLINE_OPEN;
    if (scanner->inline_depth < inline_depth_max) scanner->inline_depth += 1;
    assert(scanner->inline_depth > 0);
    return true;
}

static bool scan_inline_close(Scanner *scanner, TSLexer *lexer) {
    assert(lexer->lookahead == '}');
    advance(lexer);
    lexer->mark_end(lexer);
    lexer->result_symbol = INLINE_CLOSE;
    if (scanner->inline_depth > 0) scanner->inline_depth -= 1;
    return true;
}

// At a `"` in code: an UNCLOSED_STRING when the line ends before the closing quote; a closed
// string is left to the grammar's token.
static bool scan_unclosed_string(TSLexer *lexer) {
    assert(lexer->lookahead == '"');
    advance(lexer);
    uint32_t bytes_read = 1;
    while (bytes_read < file_bytes_max) {
        const int32_t character = lexer->lookahead;
        if (lexer->eof(lexer) || character == '\n' || character == '\r') break;
        if (character == '"') return false;
        advance(lexer);
        bytes_read += 1;
        if (character == '\\' && !lexer->eof(lexer) && lexer->lookahead != '\n') {
            advance(lexer);
            bytes_read += 1;
        }
    }
    assert(bytes_read <= file_bytes_max);
    lexer->mark_end(lexer);
    lexer->result_symbol = UNCLOSED_STRING;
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
    assert(word != NULL);
    for (uint32_t index = 0; index < declaration_word_count; index += 1) {
        if (word_equals(word, declaration_words[index])) return true;
    }
    return false;
}

// Whether `word` can't go on inside an open block of `kind` (spec §14.3, §14.4).
static bool ends_block(uint32_t kind, const char *word) {
    assert(kind < block_kind_count);
    assert(word != NULL);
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
    assert(valid_symbols != NULL);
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

    if (!skip_whitespace(lexer)) return false;
    char closed[word_bytes_max + 1];
    if (read_word(lexer, closed) == 0) return false;
    if (word_equals(closed, block_words[kind])) return false;
    for (uint32_t index = 0; index < block_kind_count; index += 1) {
        if (word_equals(closed, block_words[index])) return true;
    }
    return false;
}

// Text tokens of a PROSE, PROMPT or TAG line, or of a choice, before the line ends.
static bool scan_line_text(Scanner *scanner, TSLexer *lexer, const bool *valid_symbols) {
    assert(!lexer->eof(lexer));
    const int32_t character = lexer->lookahead;
    if (character == '{') {
        return valid_symbols[INLINE_OPEN] && scan_inline_open(scanner, lexer);
    }
    if (character == '}') {
        return valid_symbols[INLINE_CLOSE] && scan_inline_close(scanner, lexer);
    }
    if (character == '\\') return scan_backslash(lexer, valid_symbols);
    return scan_text(lexer, valid_symbols[CHOICE_FRAGMENT]);
}

void *tree_sitter_kreate_external_scanner_create(void) {
    Scanner *scanner = ts_calloc(1, sizeof(Scanner));
    assert(scanner != NULL);
    assert(scanner->inline_depth == 0);
    return scanner;
}

void tree_sitter_kreate_external_scanner_destroy(void *payload) {
    assert(payload != NULL);
    ts_free(payload);
}

unsigned tree_sitter_kreate_external_scanner_serialize(void *payload, char *buffer) {
    assert(payload != NULL);
    assert(buffer != NULL);
    const Scanner *scanner = payload;
    buffer[0] = (char)scanner->inline_depth;
    return 1;
}

void tree_sitter_kreate_external_scanner_deserialize(void *payload, const char *buffer,
                                                      unsigned length) {
    assert(payload != NULL);
    assert(length == 0 || buffer != NULL);
    Scanner *scanner = payload;
    scanner->inline_depth = length > 0 ? (uint8_t)buffer[0] : 0;
}

bool tree_sitter_kreate_external_scanner_scan(void *payload, TSLexer *lexer,
                                              const bool *valid_symbols) {
    assert(payload != NULL);
    assert(valid_symbols != NULL);
    Scanner *scanner = payload;
    const bool recovering = valid_symbols[ERROR_SENTINEL];
    const bool in_text = valid_symbols[TEXT_FRAGMENT] || valid_symbols[CHOICE_FRAGMENT];

    // In text, a tab is no separator but an error; in code it only separates tokens.
    skip_spaces(lexer, !(in_text && !recovering));
    lexer->mark_end(lexer);
    const LineEnd end = line_end(lexer);
    if (end == LINE_BARE_CR) {
        lexer->mark_end(lexer);
        lexer->result_symbol = BARE_CARRIAGE_RETURN;
        return true;
    }
    if (end == LINE_GOES_ON) {
        if (in_text && !recovering) return scan_line_text(scanner, lexer, valid_symbols);
        if (lexer->lookahead == '}' && valid_symbols[INLINE_CLOSE] && !recovering) {
            return scan_inline_close(scanner, lexer);
        }
        if (lexer->lookahead == '"' && valid_symbols[UNCLOSED_STRING] && !recovering) {
            if (scan_unclosed_string(lexer)) return true;
            return false;
        }
    } else if (scanner->inline_depth > 0) {
        // The line ends inside an inline form: close it here, whatever the parser expects.
        // Its end was marked before the line break.
        scanner->inline_depth -= 1;
        lexer->result_symbol = UNCLOSED_INLINE;
        return true;
    }
    if (!skip_whitespace(lexer)) return false;
    if (lexer->lookahead == '/' && valid_symbols[COMMENT] && scanner->inline_depth == 0) {
        return scan_comment(lexer);
    }
    if (recovering) return false;
    return scan_unclosed_block(lexer, valid_symbols);
}
