//! The grammar of kreate's story tests for tree-sitter.
//!
//! `language()` returns the `TSLanguage` the generated parser defines. Pass it to the
//! runtime the application links (dvui's, or upstream's): `ts_parser_set_language`. The
//! query comes embedded, for `ts_query_new`.

const std = @import("std");

/// The runtime's `TSLanguage`, opaque here so the package depends on no runtime.
pub const Language = opaque {};

/// The query files of `queries/`.
pub const queries = struct {
    pub const highlights: []const u8 = @embedFile("highlights");
};

extern fn tree_sitter_krtest() callconv(.c) *const Language;

pub fn language() *const Language {
    const result = tree_sitter_krtest();
    std.debug.assert(@intFromPtr(result) != 0);
    return result;
}
