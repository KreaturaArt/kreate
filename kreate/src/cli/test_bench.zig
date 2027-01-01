//! Runs one story test after the other on a linked story (spec §11.2), for `kreate test` and for
//! an editor. All memory is asked for once, and the story is made fresh for each test.

const std = @import("std");
const assert = std.debug.assert;
const kreate = @import("kreate");
const Cover = @import("test_cover.zig").Cover;
const Shelf = @import("pack_shelf.zig").Shelf;
const krtest_read = kreate.krtest_read;
const krtest_check = kreate.krtest_check;
const krtest_run = kreate.krtest_run;

const Story = kreate.Story;
const alignment = std.mem.Alignment.fromByteUnits(kreate.alignment_max);

pub const extension = ".krtest";

pub const Bench = struct {
    linking: *const kreate.Linking,
    fields: []const @import("compiler").story_event_data.Field,
    story: *Story,
    story_memory: []align(kreate.alignment_max) u8,
    script: *krtest_read.Script,
    transcript: *krtest_run.Transcript,
    saved: []u8,
    /// Where `language` finds the story's packs.
    shelf: *Shelf,
    /// What the tests reach, if that is asked for.
    cover: ?*Cover,

    pub fn init(
        arena: std.mem.Allocator,
        linking: *const kreate.Linking,
        shelf: *Shelf,
        covers: bool,
    ) error{OutOfMemory}!Bench {
        const linked = linking.linked.?;
        const story_bytes: usize = @intCast(Story.memory_bytes(linked));
        var bench: Bench = .{
            .linking = linking,
            .fields = try krtest_check.fields_of(arena, linking),
            .story = try arena.create(Story),
            .story_memory = try arena.alignedAlloc(u8, alignment, story_bytes),
            .script = try arena.create(krtest_read.Script),
            .transcript = try arena.create(krtest_run.Transcript),
            // A save holds less than the story's memory.
            .saved = try arena.alloc(u8, story_bytes),
            .shelf = shelf,
            .cover = null,
        };
        if (covers) {
            const cover = try arena.create(Cover);
            cover.* = try .init(arena, linked);
            bench.cover = cover;
        }
        assert(bench.story_memory.len == story_bytes);
        return bench;
    }

    /// Reads, checks and runs `test_file`; whether it passed. Each failure is a line of `out`:
    /// `PATH:LINE: ` and why, or `PATH:LINE:COLUMN: ` for one that doesn't read.
    pub fn run_test(
        bench: *Bench,
        test_file: kreate.File,
        folder: krtest_run.Folder,
        out: *std.Io.Writer,
    ) kreate.run.Error!bool {
        const path = test_file.path;
        const script = bench.script;
        krtest_read.read(script, test_file.bytes);
        for (script.failures()) |failure| {
            out.print("{s}:{d}:{d}: {s}\n", .{
                path,
                failure.line,
                failure.column,
                failure.message,
            }) catch {};
        }
        if (script.failures().len > 0) return false;
        var runner: krtest_run.Runner = .{
            .story = bench.story,
            .path = path,
            .writer = out,
            .transcript = bench.transcript,
            .saved = bench.saved,
            .folder = folder,
            .packs = bench.shelf.source(),
        };
        const linked = bench.linking.linked.?;
        bench.story.* = try .init(linked, bench.story_memory, runner.host());
        if (bench.cover) |cover| cover.watch(bench.story);
        var checking: krtest_check.Checking = .{
            .story = bench.story,
            .fields = bench.fields,
            .path = path,
            .writer = out,
        };
        if (krtest_check.check(&checking, script) > 0) return false;
        return krtest_run.run(&runner, script) == 0;
    }
};
