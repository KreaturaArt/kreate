//! A story of the editor's own to try an event on (spec §12.5.2), from its start: played by a
//! console, as `kreate play` does, with lines of text to and from it. The game's state and the
//! scene have no part in it.

const std = @import("std");
const Allocator = std.mem.Allocator;
const kreate = @import("kreate");

const Console = kreate.console.Console;
const Story = kreate.Story;
const alignment: std.mem.Alignment = .fromByteUnits(kreate.alignment_max);

pub const Trial = struct {
    /// Everything that it holds, but for what it says.
    arena: std.heap.ArenaAllocator,
    said: std.Io.Writer.Allocating,
    console: *Console,

    /// At its place for good: the console writes to it. `place` is the story's folder on the disk,
    /// and `linking` outlives the trial.
    pub fn init(
        trial: *Trial,
        allocator: Allocator,
        io: std.Io,
        place: []const u8,
        linking: *const kreate.Linking,
    ) !void {
        const linked = linking.linked.?;
        trial.* = .{ .arena = .init(allocator), .said = .init(allocator), .console = undefined };
        errdefer trial.deinit();
        const arena = trial.arena.allocator();
        const story_bytes: usize = @intCast(Story.memory_bytes(linked));
        const story = try arena.create(Story);
        trial.console = try arena.create(Console);
        trial.console.init(.{
            .story = story,
            .fields = try kreate.krtest_check.fields_of(arena, linking),
            .folder = .of(io, .cwd(), try arena.dupe(u8, place), arena),
            .saved = try arena.alloc(u8, story_bytes),
            .out = &trial.said.writer,
        });
        const memory = try arena.alignedAlloc(u8, alignment, story_bytes);
        story.* = try .init(linked, memory, trial.console.runner.host());
        trial.console.attach();
    }

    // lint: allow recursion: it calls its parts'.
    pub fn deinit(trial: *Trial) void {
        trial.said.deinit();
        trial.arena.deinit();
        trial.* = undefined;
    }

    /// What came of the command `line`, until the next one.
    pub fn run(trial: *Trial, line: []const u8) []const u8 {
        trial.said.clearRetainingCapacity();
        if (std.mem.eql(u8, std.mem.trim(u8, line, " \t"), "help")) return kreate.console.help;
        _ = trial.console.run_line(line) catch return "out of memory\n";
        return trial.said.written();
    }
};
