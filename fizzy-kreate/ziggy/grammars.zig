//! The grammars of Ziggy's documents and schemas for tree-sitter, each with its highlights: the
//! parsers of the Ziggy that kreate pins, and kreate's own queries (README.md).

const std = @import("std");
const data_grammar = @import("tree-sitter-ziggy");
const schema_grammar = @import("tree-sitter-ziggy-schema");

/// The runtime's `TSLanguage`.
pub const Language = opaque {};

pub const Grammar = struct { language: *const Language, highlights: []const u8 };

pub fn data() Grammar {
    return grammar_of(@ptrCast(data_grammar.language()), @embedFile("data.scm"));
}

pub fn schema() Grammar {
    return grammar_of(@ptrCast(schema_grammar.language()), @embedFile("schema.scm"));
}

fn grammar_of(language: *const Language, highlights: []const u8) Grammar {
    std.debug.assert(@intFromPtr(language) != 0);
    std.debug.assert(highlights.len > 0);
    return .{ .language = language, .highlights = highlights };
}
