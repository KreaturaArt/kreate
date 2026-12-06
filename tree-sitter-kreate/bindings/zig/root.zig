//! The kreate grammar for tree-sitter.
//!
//! `language()` returns the `TSLanguage` the generated parser defines. Pass it to the
//! runtime the application links (dvui's, or upstream's): `ts_parser_set_language`. The
//! query files come embedded, for `ts_query_new`.

const std = @import("std");

/// The runtime's `TSLanguage`, opaque here so the package depends on no runtime.
pub const Language = opaque {};

/// The parser ABI the generated parser uses (`tree-sitter generate --abi`).
pub const abi_version: u32 = 15;

/// The query files of `queries/`.
pub const queries = struct {
    pub const highlights: []const u8 = @embedFile("highlights");
    pub const locals: []const u8 = @embedFile("locals");
    pub const tags: []const u8 = @embedFile("tags");
    pub const folds: []const u8 = @embedFile("folds");
    pub const indents: []const u8 = @embedFile("indents");
    pub const textobjects: []const u8 = @embedFile("textobjects");
};

extern fn tree_sitter_kreate() callconv(.c) *const Language;

pub fn language() *const Language {
    const result = tree_sitter_kreate();
    std.debug.assert(@intFromPtr(result) != 0);
    return result;
}
