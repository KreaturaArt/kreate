//! What CHANGELOG.md says of a version. That is what its release says too.

const std = @import("std");
const assert = std.debug.assert;
const Run = @import("run.zig").Run;

pub const path = "CHANGELOG.md";

/// Why `version` can't be released by what the changelog says, or null if it can.
pub fn problem_with(run: *Run, changes: []const u8, version: []const u8) !?[]const u8 {
    const section = section_of(changes, version) orelse {
        return try run.print("CHANGELOG.md has no '## {s} (YYYY-MM-DD)'", .{version});
    };
    const day = std.mem.trim(u8, section.heading["## ".len + version.len ..], " ()");
    if (is_day(day)) return null;
    return try run.print(
        "CHANGELOG.md has '{s}', without the day of the release as (YYYY-MM-DD)",
        .{section.heading},
    );
}

const Section = struct { heading: []const u8, text: []const u8 };

/// A version's heading, and the text below it up to the next one.
pub fn section_of(changes: []const u8, version: []const u8) ?Section {
    assert(version.len > 0);
    var from: u64 = 0;
    while (std.mem.indexOfPos(u8, changes, from, "\n## ")) |line_end| {
        const start = line_end + 1;
        const heading_end = std.mem.indexOfScalarPos(u8, changes, start, '\n') orelse changes.len;
        assert(heading_end > from);
        const heading = changes[start..heading_end];
        const rest = heading["## ".len..];
        if (std.mem.startsWith(u8, rest, version) and
            std.mem.startsWith(u8, rest[version.len..], " "))
        {
            const end = std.mem.indexOfPos(u8, changes, heading_end, "\n## ") orelse changes.len;
            return .{ .heading = heading, .text = changes[heading_end..end] };
        }
        from = heading_end;
    }
    return null;
}

pub fn is_day(text: []const u8) bool {
    if (text.len != "YYYY-MM-DD".len) return false;
    for (text, "dddd-dd-dd") |character, expected| {
        const fits = if (expected == 'd') std.ascii.isDigit(character) else character == '-';
        if (!fits) return false;
    }
    return true;
}
