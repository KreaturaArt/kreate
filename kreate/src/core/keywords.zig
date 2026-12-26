//! The 31 words reserved everywhere in a `.krt` file (spec §2.5). A key that names an item
//! (`kreate: enum NAME`, §3.6.5) must not be one.

const std = @import("std");

pub const keywords = [_][]const u8{
    // Structure
    "area", "cue",      "end",     "do",     "say",  "with",      "needs", "wants",  "ask",
    // Declarations
    "var",  "function", "routine", "extern", "enum", "character", "actor",
    // Dispatch
    "on",     "bark",
    // How often
    "once", "again",    "side",
    // Rows
       "if",     "else", "also",      "go",    "finish",
    // Conditions
    "and",
    "or",   "not",      "has",     "lacks",
};

comptime {
    if (keywords.len != 31) @compileError("spec §2.5 reserves 31 words");
}

pub fn is_keyword(word: []const u8) bool {
    std.debug.assert(word.len <= std.math.maxInt(u32));
    for (keywords) |keyword| {
        if (std.mem.eql(u8, word, keyword)) return true;
    }
    return false;
}

test "keywords" {
    try std.testing.expect(is_keyword("cue"));
    try std.testing.expect(!is_keyword("card"));
}
