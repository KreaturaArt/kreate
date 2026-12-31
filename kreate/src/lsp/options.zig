//! The server's command line, `[--story-memory MIB]` (spec §11.5.9).

const std = @import("std");
const limits = @import("limits.zig");

/// The memory of a story, in MiB; null for a command line that isn't the server's.
pub fn story_mebibytes(arguments: []const []const u8) ?u32 {
    if (arguments.len == 0) return limits.story_mebibytes_default;
    if (arguments.len != 2) return null;
    if (!std.mem.eql(u8, arguments[0], "--story-memory")) return null;
    const mebibytes = std.fmt.parseUnsigned(u32, arguments[1], 10) catch return null;
    if (mebibytes < limits.story_mebibytes_min) return null;
    if (mebibytes > limits.story_mebibytes_max) return null;
    return mebibytes;
}
