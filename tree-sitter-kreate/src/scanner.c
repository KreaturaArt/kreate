// External scanner for kreate.
//
// It is stateless: every decision comes from the input and from `valid_symbols`, the tokens
// the parser accepts at this point (goals.md §1.5: no modes, no flags). Serialization writes
// nothing.
//
// Tokens:
// - COMMENT: `//` to the end of the line. `//!` is reserved and never a comment (spec §2.2),
//   and `///` followed by anything but `/` is a note, lexed by the grammar.

#include "tree_sitter/parser.h"

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

enum TokenType {
    COMMENT,
    TOKEN_TYPE_COUNT,
};

// spec §13.1: a line token holds at most 1024 bytes.
enum { line_token_bytes_max = 1024 };

static bool is_line_end(TSLexer *lexer) {
    return lexer->eof(lexer) || lexer->lookahead == '\n' || lexer->lookahead == '\r';
}

static void advance(TSLexer *lexer) {
    assert(!lexer->eof(lexer));
    lexer->advance(lexer, false);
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
    while (lexer->lookahead == ' ' || lexer->lookahead == '\t' || lexer->lookahead == '\n' ||
           lexer->lookahead == '\r') {
        lexer->advance(lexer, true);
    }
    if (valid_symbols[COMMENT] && lexer->lookahead == '/') return scan_comment(lexer);
    return false;
}
