//! The grammars of Ziggy's documents and schemas for tree-sitter (README.md), each with its
//! highlights.

const std = @import("std");

/// The runtime's `TSLanguage`.
pub const Language = opaque {};

pub const Grammar = struct { language: *const Language, highlights: []const u8 };

extern fn tree_sitter_ziggy() callconv(.c) *const Language;
extern fn tree_sitter_ziggy_schema() callconv(.c) *const Language;

pub fn data() Grammar {
    return grammar_of(tree_sitter_ziggy(), @embedFile("data.scm"));
}

pub fn schema() Grammar {
    return grammar_of(tree_sitter_ziggy_schema(), @embedFile("schema.scm"));
}

fn grammar_of(language: *const Language, highlights: []const u8) Grammar {
    std.debug.assert(@intFromPtr(language) != 0);
    std.debug.assert(highlights.len > 0);
    return .{ .language = language, .highlights = highlights };
}
