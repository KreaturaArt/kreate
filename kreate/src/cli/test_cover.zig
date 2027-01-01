//! What a story's tests leave out (spec §11.2.6): `kreate test --cover` names each option that
//! no test picks and each cue that none plays, in the order of the files, each with its place.
//! A mistake in one of them passes every test. An editor keeps what each test reached apart, so
//! that one that runs again counts anew.

const std = @import("std");
const assert = std.debug.assert;
const kreate = @import("kreate");

const Linked = kreate.Linked;
const find_owners = @import("lines_options.zig").find_owners;
const Notice = kreate.observer.Notice;
const Place = kreate.cue_table.Place;
const Story = kreate.Story;
const Writer = std.Io.Writer;

/// A cue or an option of the story, by its record.
pub const Entry = struct {
    place: Place,
    what: union(enum) { cue: u32, option: u32 },

    fn less_than(_: void, left: Entry, right: Entry) bool {
        if (left.place.file != right.place.file) return left.place.file < right.place.file;
        if (left.place.line != right.place.line) return left.place.line < right.place.line;
        return left.place.column < right.place.column;
    }
};

pub const Cover = struct {
    linked: *const Linked,
    /// Whether a test played each cue, in a step or as a bark, and took each option, by record:
    /// the cues, then the options.
    reached: []bool,
    cues: []bool,
    options: []bool,
    /// Each option's cue: the one that offers it, or whose `ask` does.
    option_cues: []const u32,
    /// Room for every cue and option.
    entries: []Entry,

    pub fn init(
        arena: std.mem.Allocator,
        linked: *const Linked,
    ) error{OutOfMemory}!Cover {
        const cues_count = linked.tables.cues.len;
        const reached = try arena.alloc(bool, cues_count + linked.tables.options.len);
        @memset(reached, false);
        return .{
            .linked = linked,
            .reached = reached,
            .cues = reached[0..cues_count],
            .options = reached[cues_count..],
            .option_cues = (try find_owners(arena, linked)).option_cues,
            .entries = try arena.alloc(Entry, reached.len),
        };
    }

    /// Forgets what was reached.
    pub fn clear(cover: *Cover) void {
        @memset(cover.reached, false);
    }

    /// Adds what tests of the same linked story reached, a copy of `reached`.
    pub fn add(cover: *Cover, reached: []const bool) void {
        assert(reached.len == cover.reached.len);
        for (cover.reached, reached) |*all, one| all.* = all.* or one;
    }

    /// Hears what `story`, one test's, plays from now on.
    pub fn watch(cover: *Cover, story: *Story) void {
        assert(story.linked == cover.linked);
        assert(story.observer == null);
        story.observer = .{ .context = cover, .observe = observe };
    }

    fn observe(context: *anyopaque, story: *Story, notice: Notice) void {
        const cover: *Cover = @ptrCast(@alignCast(context));
        assert(story.linked == cover.linked);
        switch (notice) {
            .played => |cue| cover.cues[cue] = true,
            .taken => |option| cover.options[option] = true,
            else => {},
        }
    }

    /// Writes what no test reached, a line each, then how much that is; whether it is nothing.
    pub fn report(cover: *Cover, writer: *Writer) Writer.Error!bool {
        const entries = cover.missing();
        for (entries) |entry| {
            const path = cover.linked.files[entry.place.file].path;
            try writer.print("{s}:{d}:{d}: ", .{ path, entry.place.line, entry.place.column });
            try cover.write_entry(&entry, writer);
            try writer.writeAll("\n");
        }
        if (entries.len == 0) {
            try writer.writeAll("kreate: the tests play every cue and pick every option\n");
            return true;
        }
        try writer.print("kreate: the tests leave out {d} of {d} cues and {d} of {d} options\n", .{
            count_missing(cover.cues),
            cover.cues.len,
            count_missing(cover.options),
            cover.options.len,
        });
        return false;
    }

    pub fn count_missing(reached: []const bool) u32 {
        return @intCast(std.mem.countScalar(bool, reached, false));
    }

    /// Writes what an entry is, without its place: `no test plays fair.stall`.
    pub fn write_entry(
        cover: *const Cover,
        entry: *const Entry,
        writer: *Writer,
    ) Writer.Error!void {
        switch (entry.what) {
            .cue => |cue| {
                try writer.writeAll("no test plays ");
                try cover.write_cue(cue, writer);
            },
            .option => |option| try cover.write_option(option, writer),
        }
    }

    /// The cues and options that no test reached, by their places. They hold until the next ones.
    pub fn missing(cover: *Cover) []const Entry {
        const table: kreate.cue_table.Table = .{ .linked = cover.linked };
        const tables = &cover.linked.tables;
        var count: u32 = 0;
        for (cover.cues, 0..) |played, cue| {
            if (played) continue;
            const place = table.declaration_place(tables.cues[cue].declaration.to_int());
            cover.entries[count] = .{ .place = place, .what = .{ .cue = @intCast(cue) } };
            count += 1;
        }
        for (cover.options, 0..) |taken, option| {
            if (taken) continue;
            const place = table.position_place(tables.options[option].position);
            cover.entries[count] = .{ .place = place, .what = .{ .option = @intCast(option) } };
            count += 1;
        }
        const entries = cover.entries[0..count];
        std.mem.sort(Entry, entries, {}, Entry.less_than);
        return entries;
    }

    fn write_cue(cover: *const Cover, cue: u32, writer: *Writer) Writer.Error!void {
        const declaration = cover.linked.tables.cues[cue].declaration.to_int();
        return kreate.cue_table.write_path(cover.linked, writer, declaration);
    }

    /// A named option by its path, another by its title and its cue's path.
    fn write_option(cover: *const Cover, record: u32, writer: *Writer) Writer.Error!void {
        const linked = cover.linked;
        const option = linked.tables.options[record];
        if (!option.declaration.is_none()) {
            try writer.writeAll("no test picks ");
            const declaration = option.declaration.to_int();
            return kreate.cue_table.write_path(linked, writer, declaration);
        }
        if (option.flags.title) {
            // As written: from its `?`.
            const written = linked.tree.strings.get(option.title_source);
            const title = std.mem.trimStart(u8, written, "? ");
            try writer.print("no test picks \"{s}\" of ", .{title});
        } else {
            try writer.writeAll("no test takes the fallback of ");
        }
        return cover.write_cue(cover.option_cues[record], writer);
    }
};
