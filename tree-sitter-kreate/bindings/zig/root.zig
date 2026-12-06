//! The kreate grammar for tree-sitter.
//!
//! `language()` returns the `TSLanguage` the generated parser defines. Pass it to the
//! runtime the application links (dvui's, or upstream's): `ts_parser_set_language`.

const std = @import("std");

/// The runtime's `TSLanguage`, opaque here so the package depends on no runtime.
pub const Language = opaque {};

/// The parser ABI the generated parser uses (`tree-sitter generate --abi`).
pub const abi_version: u32 = 15;

extern fn tree_sitter_kreate() callconv(.c) *const Language;

pub fn language() *const Language {
    const result = tree_sitter_kreate();
    std.debug.assert(@intFromPtr(result) != 0);
    return result;
}
