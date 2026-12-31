//! What the compiler, the runtime and `kreate_data` share: the limits of spec §13.1, the
//! keywords of §2.5, the bounded stack their parsers use instead of recursion, typed `u32`
//! indices, the code's instructions and built-ins, and what kreate knows of languages.

const std = @import("std");

pub const limits = @import("limits.zig");
pub const keywords = @import("keywords.zig");
pub const source_place = @import("source_place.zig");
pub const BoundedStack = @import("bounded_stack.zig").BoundedStack;
pub const Index = @import("index.zig").Index;
pub const code = @import("code.zig");
pub const builtins = @import("builtins.zig");
pub const languages = @import("languages.zig");
pub const Language = languages.Language;
pub const nearest = @import("nearest.zig");
pub const WholeRange = @import("whole_range.zig").WholeRange;

/// The opposite of an assert, as TigerBeetle and zirp write it: says that `condition` can be
/// true and can be false, so a reader (or a fuzzer) knows both cases happen.
pub fn maybe(condition: bool) void {
    std.debug.assert(condition or !condition);
}

test {
    _ = limits;
    _ = keywords;
    _ = source_place;
    _ = @import("bounded_stack.zig");
    _ = @import("index.zig");
    _ = @import("whole_range.zig");
    _ = code;
    _ = builtins;
    _ = nearest;
    _ = @import("languages_test.zig");
}
