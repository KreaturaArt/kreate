//! What a release needs beside its builds. The workflow release.yml runs it, and so can anyone; it
//! fetches and sends nothing. docs/releasing.md has the steps. ROOT is the repository's folder.
//!
//!     release ROOT check [TAG]
//!     release ROOT version VERSION
//!     release ROOT gather PARTS RELEASE REPOSITORY DAY [MANIFEST]
//!
//! `check` says why the tag can't be released. Without one it says what is still to do, and fails
//! only at what is wrong at any time. `version` gives every part a new version. `gather` makes the
//! folder RELEASE, with all that is published, from PARTS, the workflow's artifacts. MANIFEST is
//! the one for fizzy's store that the latest release has.

const std = @import("std");
const Io = std.Io;
const check = @import("check.zig").check;
const gather = @import("gather.zig").gather;
const Run = @import("run.zig").Run;
const versions = @import("versions.zig");

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    var run: Run = .{ .arena = arena, .io = init.io };
    const said = command(&run, Io.Dir.cwd(), arguments[1..]) catch |failure| switch (failure) {
        error.Refused => {
            std.debug.print("error: {s}\n", .{run.problem});
            return 1;
        },
        else => return failure,
    };
    std.debug.print("{s}\n", .{said});
    return 0;
}

/// Gives what to say of it.
pub fn command(run: *Run, folder: Io.Dir, words: []const [:0]const u8) ![]const u8 {
    if (words.len < 2) return refuse_words(run);
    const root = folder.openDir(run.io, words[0], .{}) catch |failure| {
        return run.refuse("can't open {s}: {t}", .{ words[0], failure });
    };
    const rest = words[2..];
    if (std.mem.eql(u8, words[1], "check") and rest.len <= 1) {
        return check(run, root, if (rest.len == 1) rest[0] else null);
    }
    if (std.mem.eql(u8, words[1], "version") and rest.len == 1) {
        return versions.change(run, root, rest[0]);
    }
    if (std.mem.eql(u8, words[1], "gather") and rest.len >= 4 and rest.len <= 5) {
        return gather(run, root, .{
            .parts_path = rest[0],
            .release_path = rest[1],
            .repository = rest[2],
            .day = rest[3],
            .manifest_path = if (rest.len == 5) rest[4] else null,
        });
    }
    return refuse_words(run);
}

fn refuse_words(run: *Run) error{ Refused, OutOfMemory } {
    return run.refuse("say `ROOT check [TAG]`, `ROOT version VERSION`, or " ++
        "`ROOT gather PARTS RELEASE REPOSITORY DAY [MANIFEST]`", .{});
}

test {
    _ = @import("check_test.zig");
    _ = @import("gather_test.zig");
}
