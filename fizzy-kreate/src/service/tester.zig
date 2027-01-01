//! Runs the story tests (spec §11.2) of the story that plays, on the service's thread: one in
//! each turn of the clerk's, so that what the writer does comes between two. They run on the
//! player's link, once that is the story as it is written, and are read from the disk. What ran
//! on another link is old until it runs again.

const std = @import("std");
const assert = std.debug.assert;
const kreate = @import("kreate");
const cli = @import("kreate_cli");
const boundary = @import("../boundary.zig");
const board = @import("board.zig");
const Link = @import("stage.zig").Link;
const Missed = @import("missed.zig").Missed;
const Sheet = @import("tray.zig").Sheet;
const path_bytes_max = @import("desk.zig").path_bytes_max;

const Allocator = std.mem.Allocator;
const Arena = std.heap.ArenaAllocator;
const Dir = std.Io.Dir;
const Row = boundary.Row;
const Rows = Sheet(Row);

const extension = ".krtest";
/// As many as `kreate test` runs.
const tests_max = 1024;
const root_bytes_max = 2 * path_bytes_max;
/// Of what a test says, the first bytes: a test that goes wrong early says much.
const said_bytes_max = 16 * 1024;
const gpa = std.heap.smp_allocator;

const Test = struct {
    /// Of its file, with the extension.
    name: []const u8,
    state: enum { unrun, waiting, passed, failed } = .unrun,
    /// A line for each failure, `:LINE: ` and why.
    said: []const u8 = "",
    /// Of the link that it ran on.
    link_number: u64 = 0,
    /// Which cues and options it reached on that link, as the cover has them.
    reached: []const bool = &.{},

    fn free(one: *Test) void {
        gpa.free(one.name);
        gpa.free(one.said);
        gpa.free(one.reached);
        one.* = undefined;
    }

    fn finish(one: *Test, passed: bool, said: []const u8, link_number: u64) void {
        gpa.free(one.said);
        const kept = said[0..@min(said.len, said_bytes_max)];
        one.said = gpa.dupe(u8, kept) catch "";
        one.state = if (passed) .passed else .failed;
        one.link_number = link_number;
    }
};

/// What tests run on, for one link.
const Workbench = struct {
    /// Of the link that it was made for.
    number: u64,
    context: cli.Context,
    /// The link's own may have the packs of catalogs that changed since.
    shelf: cli.PackShelf,
    bench: cli.TestBench,
    /// For what the shelf says while no test runs: nobody hears it.
    nowhere: std.Io.Writer.Discarding,

    /// It must stay where it is.
    fn init(
        workbench: *Workbench,
        io: std.Io,
        arena: Allocator,
        path: []const u8,
        link: *Link,
    ) !void {
        workbench.number = link.number;
        workbench.nowhere = .init(&.{});
        workbench.context = .{
            .io = io,
            .arena = arena,
            .gpa = gpa,
            .cwd = .cwd(),
            .out = &workbench.nowhere.writer,
            .err = &workbench.nowhere.writer,
        };
        const story = try arena.dupe(u8, path);
        workbench.shelf = try .init(&workbench.context, story, &link.linking);
        workbench.bench = try .init(arena, &link.linking, &workbench.shelf, true);
    }
};

/// It must stay where it is.
pub const Tester = struct {
    io: std.Io,
    /// The story whose tests they are, as the player has its path.
    story_memory: [root_bytes_max]u8,
    story_len: u32,
    tests: std.ArrayList(Test),
    /// The folder may have others.
    is_list_wanted: bool,
    /// Each change of the story runs them all, and each of a test that one.
    runs_always: bool,
    /// All are to run on the same link.
    runs_all: bool,
    bench_arena: Arena,
    workbench: ?*Workbench,
    missed: Missed,
    /// Of the last link that they could run on.
    link_number: u64,
    /// Something changed since they were shown.
    is_new: bool,

    /// The memory isn't filled.
    pub fn init(tester: *Tester, io: std.Io) void {
        tester.io = io;
        tester.story_len = 0;
        tester.tests = .empty;
        tester.is_list_wanted = false;
        tester.runs_always = false;
        tester.runs_all = false;
        tester.bench_arena = .init(std.heap.page_allocator);
        tester.workbench = null;
        tester.missed = .init();
        tester.link_number = 0;
        tester.is_new = false;
    }

    pub fn deinit(tester: *Tester) void {
        tester.forget();
        tester.tests.deinit(gpa);
        tester.missed.deinit();
        tester.bench_arena.deinit();
    }

    fn forget(tester: *Tester) void {
        for (tester.tests.items) |*one| one.free();
        tester.tests.clearRetainingCapacity();
        tester.story_len = 0;
        tester.runs_all = false;
        tester.drop_bench();
        tester.missed.forget();
        tester.is_new = true;
    }

    fn drop_bench(tester: *Tester) void {
        tester.workbench = null;
        _ = tester.bench_arena.reset(.free_all);
    }

    fn story(tester: *const Tester) []const u8 {
        return tester.story_memory[0..tester.story_len];
    }

    // What fizzy tells.

    pub fn obey(tester: *Tester, play: *const boundary.Play) void {
        switch (play.order) {
            .run_tests => {
                const path = play.words.slice();
                if (path.len == 0) return tester.run_all();
                const index = tester.find(tester.name_of(path) orelse return) orelse return;
                tester.tests.items[index].state = .waiting;
            },
            .run_tests_always => {
                const runs = play.number != 0;
                if (tester.runs_always == runs) return;
                tester.runs_always = runs;
                if (runs) tester.run_all();
            },
            else => unreachable,
        }
        tester.is_new = true;
    }

    fn run_all(tester: *Tester) void {
        tester.runs_all = true;
        tester.is_list_wanted = true;
        for (tester.tests.items) |*one| one.state = .waiting;
        tester.is_new = true;
    }

    /// The file at `path` changed on the disk.
    pub fn hear(tester: *Tester, path: []const u8) void {
        if (tester.story_len == 0) return;
        var buffer: [root_bytes_max]u8 = undefined;
        const root = root_of(tester.story());
        const catalogs = board.join(&buffer, root, "l10n") orelse return;
        if (std.mem.startsWith(u8, path, catalogs)) return tester.hear_any();
        const folder = board.join(&buffer, root, "tests") orelse return;
        if (!std.mem.startsWith(u8, path, folder)) return;
        tester.is_list_wanted = true;
        if (tester.name_of(path)) |name| {
            return tester.make_old(&tester.tests.items[tester.find(name) orelse return]);
        }
        // Any of them may read it.
        tester.hear_any();
    }

    fn make_old(tester: *Tester, one: *Test) void {
        one.link_number = 0;
        tester.missed.is_current = false;
        if (tester.runs_always) one.state = .waiting;
        tester.is_new = true;
    }

    /// Any file may have changed.
    pub fn hear_any(tester: *Tester) void {
        tester.is_list_wanted = true;
        tester.drop_bench();
        for (tester.tests.items) |*one| tester.make_old(one);
    }

    /// The name of the story's test at `path`, or null.
    fn name_of(tester: *const Tester, path: []const u8) ?[]const u8 {
        var buffer: [root_bytes_max]u8 = undefined;
        const folder = board.join(&buffer, root_of(tester.story()), "tests") orelse return null;
        if (!std.mem.startsWith(u8, path, folder)) return null;
        const rest = path[folder.len..];
        if (rest.len < 2 or (rest[0] != '/' and rest[0] != '\\')) return null;
        return if (is_test_of(tester.story(), rest[1..])) rest[1..] else null;
    }

    fn find(tester: *const Tester, name: []const u8) ?u32 {
        for (tester.tests.items, 0..) |*one, index| {
            if (std.mem.eql(u8, one.name, name)) return @intCast(index);
        }
        return null;
    }

    // What the clerk does.

    /// Does one thing of what there is to do for the story at `path`; false for nothing. `link` is
    /// the story as it is written, or null while it doesn't link or isn't linked yet.
    pub fn take_step(tester: *Tester, path: []const u8, link: ?*Link) bool {
        assert(path.len > 0 or link == null);
        if (!std.mem.eql(u8, tester.story(), path)) {
            tester.forget();
            @memcpy(tester.story_memory[0..path.len], path);
            tester.story_len = @intCast(path.len);
            tester.is_list_wanted = path.len > 0;
        }
        if (tester.is_list_wanted) {
            tester.is_list_wanted = false;
            tester.list() catch {};
            return true;
        }
        const newest = link orelse return false;
        if (tester.link_number != newest.number) tester.change_link(newest);
        for (tester.tests.items) |*one| {
            if (one.state != .waiting) continue;
            tester.run(newest, one);
            tester.is_new = true;
            return true;
        }
        tester.runs_all = false;
        return tester.count_missed(newest);
    }

    /// Counts what no test reached, if all ran on `link` and it isn't counted yet; whether it was.
    fn count_missed(tester: *Tester, link: *const Link) bool {
        if (tester.missed.is_current or tester.tests.items.len == 0) return false;
        for (tester.tests.items) |*one| if (one.link_number != link.number) return false;
        const workbench = tester.workbench orelse return false;
        assert(workbench.number == link.number);
        const cover = workbench.bench.cover.?;
        cover.clear();
        for (tester.tests.items) |*one| {
            // One that couldn't run has nothing.
            if (one.reached.len > 0) cover.add(one.reached);
        }
        tester.missed.count(link, root_of(tester.story()), cover) catch return false;
        tester.is_new = true;
        return true;
    }

    fn change_link(tester: *Tester, link: *const Link) void {
        tester.link_number = link.number;
        tester.drop_bench();
        tester.missed.is_current = false;
        tester.is_new = true;
        if (tester.runs_always or tester.runs_all) {
            for (tester.tests.items) |*one| one.state = .waiting;
        }
    }

    /// Reads which tests there are. What is known of those that stay is kept.
    fn list(tester: *Tester) !void {
        var arena_state: Arena = .init(gpa);
        defer arena_state.deinit();
        const names = try names_in(tester.io, arena_state.allocator(), tester.story());
        if (tester.is_listed(names)) return;
        tester.is_new = true;
        tester.missed.is_current = false;
        if (names.len == 0) tester.missed.forget();
        var tests: std.ArrayList(Test) = try .initCapacity(gpa, names.len);
        const is_waiting = tester.runs_all or tester.runs_always;
        for (names) |name| {
            if (tester.find(name)) |index| {
                const old = &tester.tests.items[index];
                tests.appendAssumeCapacity(old.*);
                // They go with the new list.
                old.name = "";
                old.said = "";
                old.reached = &.{};
                continue;
            }
            tests.appendAssumeCapacity(.{
                .name = gpa.dupe(u8, name) catch break,
                .state = if (is_waiting) .waiting else .unrun,
            });
        }
        for (tester.tests.items) |*one| one.free();
        tester.tests.deinit(gpa);
        tester.tests = tests;
    }

    fn is_listed(tester: *const Tester, names: []const []const u8) bool {
        if (names.len != tester.tests.items.len) return false;
        for (names, tester.tests.items) |name, *one| {
            if (!std.mem.eql(u8, name, one.name)) return false;
        }
        return true;
    }

    fn run(tester: *Tester, link: *Link, one: *Test) void {
        assert(one.state == .waiting);
        if (tester.workbench) |workbench| workbench.bench.cover.?.clear();
        var said: std.Io.Writer.Allocating = .init(gpa);
        defer said.deinit();
        const passed = tester.try_test(link, one.name, &said.writer) catch |failure| passed: {
            said.clearRetainingCapacity();
            said.writer.print(":1: it can't run: {t}\n", .{failure}) catch {};
            break :passed false;
        };
        one.finish(passed, said.written(), link.number);
        tester.missed.is_current = false;
        gpa.free(one.reached);
        one.reached = &.{};
        const workbench = tester.workbench orelse return;
        one.reached = gpa.dupe(bool, workbench.bench.cover.?.reached) catch &.{};
    }

    fn try_test(tester: *Tester, link: *Link, name: []const u8, out: *std.Io.Writer) !bool {
        const workbench = tester.workbench orelse made: {
            const memory = tester.bench_arena.allocator();
            const made = try memory.create(Workbench);
            try made.init(tester.io, memory, tester.story(), link);
            tester.workbench = made;
            break :made made;
        };
        assert(workbench.number == link.number);
        workbench.context.err = out;
        defer workbench.context.err = &workbench.nowhere.writer;
        var arena_state: Arena = .init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const path = try std.mem.concat(arena, u8, &.{ root_of(tester.story()), "tests/", name });
        const limit: std.Io.Limit = .limited(kreate.krtest_read.source_bytes_max);
        const source = try Dir.cwd().readFileAlloc(tester.io, path, arena, limit);
        // Without a path each failure begins with its line.
        const test_file: kreate.File = .{ .path = "", .bytes = source };
        const folder: kreate.krtest_run.Folder =
            .of(tester.io, .cwd(), tester.story(), arena);
        return workbench.bench.run_test(test_file, folder, out);
    }

    /// The tests and what came of them, in `memory`.
    pub fn show(tester: *Tester, memory: []align(8) u8) boundary.Tests {
        tester.is_new = false;
        var rows: Rows = .init(memory);
        var shown: boundary.Tests = .{ .runs_always = tester.runs_always };
        for (tester.tests.items) |*one| {
            switch (one.state) {
                .unrun => {},
                .waiting => shown.waiting_count += 1,
                .passed => shown.passed_count += 1,
                .failed => shown.failed_count += 1,
            }
            // The rest is counted, where there are too many.
            tester.add_rows(&rows, one) catch continue;
        }
        const tests_end = rows.count;
        const missed = &tester.missed;
        missed.add_rows(&rows) catch {};
        const all = rows.list();
        shown.rows = .{ .first = all.ptr, .len = tests_end };
        shown.missed = .{ .first = all[tests_end..].ptr, .len = all.len - tests_end };
        shown.cues_count = missed.cues_count;
        shown.cues_missed = missed.cues_missed;
        shown.options_count = missed.options_count;
        shown.options_missed = missed.options_missed;
        shown.has_missed = missed.is_known;
        shown.is_missed_old = !missed.is_current;
        return shown;
    }

    fn add_rows(tester: *const Tester, rows: *Rows, one: *const Test) error{NoRoom}!void {
        const root = root_of(tester.story());
        var buffer: [root_bytes_max + Dir.max_path_bytes]u8 = undefined;
        const folder = board.join(&buffer, root, "tests") orelse return;
        var path_buffer: [root_bytes_max + Dir.max_path_bytes]u8 = undefined;
        const path = try rows.copy(board.join(&path_buffer, folder, one.name) orelse return);
        const is_old = one.link_number != tester.link_number;
        try rows.add(.{
            .path = path,
            .text = try rows.copy(one.name[0 .. one.name.len - extension.len]),
            .kind = switch (one.state) {
                .unrun => .test_unrun,
                .waiting => .test_waiting,
                .passed => .test_passed,
                .failed => .test_failed,
            },
            .is_old = is_old,
        });
        if (one.state != .failed) return;
        var lines = std.mem.tokenizeScalar(u8, one.said, '\n');
        while (lines.next()) |line| {
            var row = read_failure(line);
            row.path = path;
            row.text = try rows.copy(row.text.slice());
            row.is_old = is_old;
            try rows.add(row);
        }
    }
};

/// A failure as the bench writes it without a path: `:LINE: why` or `:LINE:COLUMN: why`.
fn read_failure(line: []const u8) Row {
    var row: Row = .{ .text = .of(line), .kind = .failure, .depth = 1 };
    if (line.len == 0 or line[0] != ':') return row;
    const head = std.mem.indexOf(u8, line, ": ") orelse return row;
    var numbers = std.mem.splitScalar(u8, line[1..@max(head, 1)], ':');
    const number = std.fmt.parseInt(u32, numbers.first(), 10) catch return row;
    const column = std.fmt.parseInt(u32, numbers.next() orelse "1", 10) catch return row;
    row.line = number -| 1;
    row.column = column -| 1;
    row.text = .of(line[head + 2 ..]);
    return row;
}

/// The folder of the story at `path`, which is a folder or a script, with the `/` at its end.
fn root_of(path: []const u8) []const u8 {
    const end = std.mem.lastIndexOfScalar(u8, path, '/') orelse return "";
    return path[0 .. end + 1];
}

/// Whether the file `name` in the folder of the tests is one of the story at `path`. The tests
/// of a story of one file have its name at their start, as others may stand beside it.
fn is_test_of(path: []const u8, name: []const u8) bool {
    if (!std.mem.endsWith(u8, name, extension)) return false;
    if (std.mem.indexOfAny(u8, name, "/\\") != null) return false;
    const script = path[root_of(path).len..];
    return std.mem.startsWith(u8, name, std.fs.path.stem(script));
}

/// The names of the tests of the story at `path`, sorted.
fn names_in(io: std.Io, arena: Allocator, path: []const u8) ![]const []const u8 {
    var names: std.ArrayList([]const u8) = .empty;
    const folder_path = try std.mem.concat(arena, u8, &.{ root_of(path), "tests" });
    var folder = Dir.cwd().openDir(io, folder_path, .{ .iterate = true }) catch |failure| {
        return if (failure == error.FileNotFound) &.{} else failure;
    };
    defer folder.close(io);
    var iterator = folder.iterate();
    while (try iterator.next(io)) |child| {
        if (child.kind == .directory or !is_test_of(path, child.name)) continue;
        if (names.items.len == tests_max) break;
        try names.append(arena, try arena.dupe(u8, child.name));
    }
    std.mem.sort([]const u8, names.items, {}, less_than);
    return names.items;
}

fn less_than(_: void, left: []const u8, right: []const u8) bool {
    return std.mem.lessThan(u8, left, right);
}

const testing = std.testing;

test "a failure's line, and the tests of a story" {
    const cases = [_]struct { []const u8, u32, u32, []const u8 }{
        .{ ":3: no option is ':4: x'", 2, 0, "no option is ':4: x'" },
        .{ ":3:5: unknown command", 2, 4, "unknown command" },
        .{ "no memory", 0, 0, "no memory" },
        .{ ": x", 0, 0, ": x" },
    };
    for (cases) |case| {
        const row = read_failure(case[0]);
        try testing.expectEqual(case[1], row.line);
        try testing.expectEqual(case[2], row.column);
        try testing.expectEqualStrings(case[3], row.text.slice());
    }
    try testing.expect(is_test_of("/a/b/", "x.krtest"));
    try testing.expect(!is_test_of("/a/b/", "x.ziggy"));
    try testing.expect(!is_test_of("/a/b/", "c/x.krtest"));
    try testing.expect(is_test_of("/a/ferry.krt", "ferry_hurried.krtest"));
    try testing.expect(!is_test_of("/a/ferry.krt", "market.krtest"));
}
