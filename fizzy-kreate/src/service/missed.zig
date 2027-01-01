//! What a story's tests leave out (spec §11.2.6), once all of them ran on one link: each cue that
//! none plays and each option that none picks, as `kreate test --cover` names them. It is kept
//! until they are counted anew, as the link may be gone by then.

const std = @import("std");
const assert = std.debug.assert;
const cli = @import("kreate_cli");
const boundary = @import("../boundary.zig");
const Link = @import("stage.zig").Link;
const Sheet = @import("tray.zig").Sheet;
const board = @import("board.zig");
const path_bytes_max = @import("desk.zig").path_bytes_max;

const Arena = std.heap.ArenaAllocator;
const Cover = cli.TestCover;
/// What `text`, as the command writes it, names: in a narrow list the verb says too little.
fn name_in(text: []const u8) []const u8 {
    for ([_][]const u8{ "no test plays ", "no test picks ", "no test takes " }) |verb| {
        if (std.mem.cutPrefix(u8, text, verb)) |name| return name;
    }
    unreachable;
}

const Entry = struct { path: []const u8, line: u32, column: u32, text: []const u8 };

pub const Missed = struct {
    arena: Arena,
    entries: []const Entry,
    /// Both kinds, and how many of them no test reached.
    cues_count: u32,
    cues_missed: u32,
    options_count: u32,
    options_missed: u32,
    /// They were counted once; otherwise there is nothing to show.
    is_known: bool,
    /// Nothing changed since.
    is_current: bool,

    pub fn init() Missed {
        return .{
            .arena = .init(std.heap.page_allocator),
            .entries = &.{},
            .cues_count = 0,
            .cues_missed = 0,
            .options_count = 0,
            .options_missed = 0,
            .is_known = false,
            .is_current = false,
        };
    }

    pub fn deinit(missed: *Missed) void {
        missed.arena.deinit();
        missed.* = undefined;
    }

    pub fn forget(missed: *Missed) void {
        missed.arena.deinit();
        missed.* = .init();
    }

    /// Takes what `cover` has, of the story of `link` whose folder is `root`.
    pub fn count(
        missed: *Missed,
        link: *const Link,
        root: []const u8,
        cover: *Cover,
    ) error{OutOfMemory}!void {
        assert(cover.linked == link.linking.linked.?);
        missed.forget();
        errdefer missed.forget();
        const arena = missed.arena.allocator();
        const found = cover.missing();
        const entries = try arena.alloc(Entry, found.len);
        for (entries, found) |*entry, *one| {
            const spot = link.spot_of(one.place);
            var text: std.Io.Writer.Allocating = .init(arena);
            cover.write_entry(one, &text.writer) catch return error.OutOfMemory;
            var buffer: [2 * path_bytes_max]u8 = undefined;
            const path = board.join(&buffer, root, spot.path) orelse spot.path;
            entry.* = .{
                .path = try arena.dupe(u8, path),
                .line = spot.line,
                .column = spot.column,
                .text = name_in(text.written()),
            };
        }
        missed.entries = entries;
        missed.cues_count = @intCast(cover.cues.len);
        missed.cues_missed = Cover.count_missing(cover.cues);
        missed.options_count = @intCast(cover.options.len);
        missed.options_missed = Cover.count_missing(cover.options);
        missed.is_known = true;
        missed.is_current = true;
        assert(entries.len == missed.cues_missed + missed.options_missed);
    }

    /// Adds a row for each of them that has room.
    pub fn add_rows(missed: *const Missed, rows: *Sheet(boundary.Row)) error{NoRoom}!void {
        for (missed.entries) |*entry| {
            try rows.add(.{
                .path = try rows.copy_path(entry.path),
                .line = entry.line,
                .column = entry.column,
                .text = try rows.copy(entry.text),
                .kind = .missed,
                .depth = 1,
                .is_old = !missed.is_current,
            });
        }
    }
};
