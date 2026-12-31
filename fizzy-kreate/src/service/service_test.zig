//! The service as the plugin has it, without a window: what is left at the desk, and what is
//! found there, frame by frame. But for the tests of its thread, the test does the clerk's turns
//! itself, by a clock of its own.

const std = @import("std");
const testing = std.testing;
const boundary = @import("../boundary.zig");
const Service = @import("../service.zig").Service;

const State = boundary.State;
const harbour = "../samples/story/harbour/harbour.krt";
const text_bytes_max = 64 * 1024;

/// How often the service asked for a frame, and what it logged last. The service has no thread
/// in the tests that look at it.
var wakes_count: std.atomic.Value(u32) = .init(0);
var log_memory: [1024]u8 = undefined;
var log_len: usize = 0;

fn wake() callconv(.c) void {
    _ = wakes_count.fetchAdd(1, .monotonic);
}

fn log(line: boundary.Bytes) callconv(.c) void {
    const text = line.slice();
    log_len = @min(text.len, log_memory.len);
    @memcpy(log_memory[0..log_len], text[0..log_len]);
}

fn panic(message: boundary.Bytes, address: u64) callconv(.c) noreturn {
    std.debug.panic("{s} at {x}", .{ message.slice(), address });
}

pub const Bench = struct {
    service: *Service,
    now: std.Io.Timestamp,
    arena: std.heap.ArenaAllocator,

    pub fn init(bench: *Bench) !void {
        const host: boundary.Host = .{ .wake = wake, .log = log, .panic = panic };
        bench.arena = .init(testing.allocator);
        bench.now = .zero;
        const Memory = [@sizeOf(Service)]u8;
        const memory = std.heap.page_allocator.rawAlloc(@sizeOf(Memory), .of(Service), 0) orelse
            return error.OutOfMemory;
        bench.service = @ptrCast(@alignCast(memory));
        bench.service.init(&host);
        bench.service.clerk.has_file_events = false;
        // Enough for the samples.
        bench.service.clerk.story_mebibytes = 16;
        log_len = 0;
    }

    pub fn deinit(bench: *Bench) void {
        bench.service.deinit();
        const memory: [*]u8 = @ptrCast(bench.service);
        std.heap.page_allocator.rawFree(memory[0..@sizeOf(Service)], .of(Service), 0);
        bench.arena.deinit();
    }

    /// The absolute path of a file of the repository's.
    pub fn path_of(bench: *Bench, path: []const u8) ![]const u8 {
        const folder: std.Io.Dir = .cwd();
        return folder.realPathFileAlloc(testing.io, path, bench.arena.allocator());
    }

    pub fn text_of(bench: *Bench, path: []const u8) ![]const u8 {
        const folder: std.Io.Dir = .cwd();
        const limit: std.Io.Limit = .limited(text_bytes_max);
        return folder.readFileAlloc(testing.io, path, bench.arena.allocator(), limit);
    }

    /// Has the clerk do all there is to do by now.
    pub fn work(bench: *Bench) !void {
        for (0..64) |_| {
            if (bench.service.clerk.take_turn(bench.now) != .worked) return;
        }
        return error.NeverIdle;
    }

    /// Lets the time pass, long enough for a story to link.
    pub fn rest(bench: *Bench) !void {
        for (0..4) |_| {
            try bench.work();
            bench.now = bench.now.addDuration(.fromMilliseconds(100));
        }
        try bench.work();
    }

    pub fn hover(bench: *Bench, place: *const boundary.Place) !struct { State, []const u8 } {
        var text: boundary.Bytes = undefined;
        const state = bench.service.hover(place, &text);
        return .{ state, text.slice() };
    }
};

pub fn place_in(path: []const u8, text: []const u8, before: []const u8) !boundary.Place {
    const start = std.mem.indexOf(u8, text, before) orelse return error.NoSuchPlace;
    return .{ .path = .of(path), .text = .of(text), .offset = start + before.len };
}

test "a hover is there some frames after it was asked for, and says more once the story linked" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    const path = try bench.path_of(harbour);
    const text = try bench.text_of(harbour);
    const place = try place_in(path, text, "on talk: ta");
    try testing.expectEqual(.pending, (try bench.hover(&place))[0]);
    try testing.expectEqual(.pending, (try bench.hover(&place))[0]);
    try bench.work();
    // Not linked yet.
    try testing.expectEqual(.nothing, (try bench.hover(&place))[0]);
    const wakes_before = wakes_count.load(.monotonic);
    try bench.rest();
    try testing.expect(wakes_count.load(.monotonic) > wakes_before);
    // The old answer, while the clerk is asked again.
    try testing.expectEqual(.nothing, (try bench.hover(&place))[0]);
    try bench.work();
    const state, const shown = try bench.hover(&place);
    try testing.expectEqual(.found, state);
    try testing.expect(std.mem.indexOf(u8, shown, "talk_mara") != null);
    try testing.expectEqualStrings("", log_memory[0..log_len]);
}

/// The items of a frame after the clerk was asked.
fn complete(bench: *Bench, place: *const boundary.Place) ![]const boundary.Item {
    var items: boundary.Items = undefined;
    _ = bench.service.complete(place, &items);
    try bench.work();
    const state = bench.service.complete(place, &items);
    try testing.expect(state != .pending);
    try testing.expectEqual(state == .found, items.len > 0);
    return items.slice();
}

test "a completion has what each item means" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    const path = try bench.path_of(harbour);
    const text = try bench.text_of(harbour);
    bench.service.desk.put(path, text);
    try bench.rest();
    // A new line in a cue, as someone types it.
    const line_start = (try place_in(path, text, "mara.trust + 1\n")).offset;
    const parts = [_][]const u8{ text[0..line_start], "ma\n", text[line_start..] };
    const typed = try std.mem.concat(bench.arena.allocator(), u8, &parts);
    const place: boundary.Place = .{
        .path = .of(path),
        .text = .of(typed),
        .offset = line_start + 2,
    };
    const items = try complete(&bench, &place);
    try testing.expectEqual(2, items.len);
    try testing.expectEqualStrings("mara", items[0].label.slice());
    try testing.expectEqualStrings("market", items[1].label.slice());
    try testing.expectEqualStrings("character", items[0].detail.slice());
    const meaning = items[0].documentation.slice();
    try testing.expect(std.mem.indexOf(u8, meaning, "Captain Mara") != null);
    try testing.expectEqualStrings("ma", typed[items[0].start..items[0].end]);
    // After a finished word and at a line's start there is nothing to offer.
    for ([_]u64{ line_start, (try place_in(path, text, "mara.trust")).offset }) |offset| {
        const other: boundary.Place = .{ .path = .of(path), .text = .of(text), .offset = offset };
        try testing.expectEqual(0, (try complete(&bench, &other)).len);
    }
}

test "two places are asked about in every frame, and both have their answer" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    const path = try bench.path_of(harbour);
    const text = try bench.text_of(harbour);
    bench.service.desk.put(path, text);
    try bench.rest();
    const places = [_]boundary.Place{
        try place_in(path, text, "on talk: "),
        // The start of `mara.trust`, which means the variable.
        try place_in(path, text, "If you pay.\n                    "),
    };
    for (0..2) |_| {
        for (&places) |*place| _ = try bench.hover(place);
        _ = bench.service.clerk.take_turn(bench.now);
    }
    const wakes_before = wakes_count.load(.monotonic);
    const names = [_][]const u8{ "area harbour.talk_mara", "var harbour.mara.trust" };
    for (&places, names) |*place, name| {
        const state, const shown = try bench.hover(place);
        try testing.expectEqual(.found, state);
        try testing.expect(std.mem.indexOf(u8, shown, name) != null);
    }
    // Nothing is left to do.
    try bench.work();
    try testing.expectEqual(wakes_before, wakes_count.load(.monotonic));
}

test "a text that changes in every frame is answered for as it is, or not yet" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    const path = try bench.path_of(harbour);
    const text = try bench.text_of(harbour);
    bench.service.desk.put(path, text);
    try bench.rest();
    const arena = bench.arena.allocator();
    var found_count: u32 = 0;
    for (0..32) |frame| {
        // A comment that grows moves everything after it.
        const comment = try arena.alloc(u8, frame + 1);
        @memset(comment, 'x');
        const changed = try std.fmt.allocPrint(arena, "// {s}\n{s}", .{ comment, text });
        const place = try place_in(path, changed, "on talk: ");
        try testing.expectEqual(.pending, (try bench.hover(&place))[0]);
        // The clerk isn't always done within a frame.
        for (0..frame % 3) |_| _ = bench.service.clerk.take_turn(bench.now);
        const state, const shown = try bench.hover(&place);
        if (state != .found) continue;
        found_count += 1;
        try testing.expect(std.mem.indexOf(u8, shown, "area harbour.talk_mara") != null);
        bench.now = bench.now.addDuration(.fromMilliseconds(16));
    }
    try testing.expectEqual(10, found_count);
}

test "a file that kreate can't read has no answers, and gets them once it can" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    const path = try bench.path_of(harbour);
    const text = try bench.text_of(harbour);
    const place = try place_in(path, text, "on talk: ");
    bench.service.desk.put(path, text);
    try bench.rest();
    const arena = bench.arena.allocator();
    const too_long = try arena.alloc(u8, 1024 * 1024 + 1);
    @memset(too_long, '\n');
    for ([_][]const u8{ "\xff\xfe", too_long }) |unreadable| {
        const bad: boundary.Place = .{ .path = .of(path), .text = .of(unreadable), .offset = 0 };
        try testing.expectEqual(.nothing, (try bench.hover(&bad))[0]);
        try bench.rest();
        try testing.expectEqual(.nothing, (try bench.hover(&bad))[0]);
        // The text is one again that there is an answer for, or that the server hasn't yet.
        _ = try bench.hover(&place);
        try bench.rest();
        _ = try bench.hover(&place);
        try bench.work();
        try testing.expectEqual(.found, (try bench.hover(&place))[0]);
    }
    // No file, and a place that isn't in the text.
    const nowhere: boundary.Place = .{ .path = .of(""), .text = .of("a"), .offset = 0 };
    const outside: boundary.Place = .{ .path = .of(path), .text = .of("a"), .offset = 2 };
    for ([_]boundary.Place{ nowhere, outside }) |bad| {
        try testing.expectEqual(.nothing, (try bench.hover(&bad))[0]);
    }
}

test "the server goes with the folder, and comes back with a file" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    const path = try bench.path_of(harbour);
    const text = try bench.text_of(harbour);
    const place = try place_in(path, text, "on talk: ");
    const clerk = &bench.service.clerk;
    for (0..3) |_| {
        try testing.expectEqual(.pending, (try bench.hover(&place))[0]);
        try bench.rest();
        try testing.expect(clerk.is_serving);
        _ = try bench.hover(&place);
        try bench.work();
        try testing.expectEqual(.found, (try bench.hover(&place))[0]);
        bench.service.desk.leave();
        try bench.work();
        try testing.expect(!clerk.is_serving);
    }
    // Neither news nor a closed file wakes it.
    bench.service.desk.close(path);
    bench.service.desk.tell(path);
    bench.service.desk.tell(null);
    try bench.work();
    try testing.expect(!clerk.is_serving);
}

test "a closed file is as it is on the disk, and a change there is heard of" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    const story = "area start\n    -> other.place\nend area\n";
    const io = testing.io;
    try folder.dir.writeFile(io, .{ .sub_path = "story.krt", .data = story });
    try folder.dir.writeFile(io, .{ .sub_path = "other.krt", .data = "area place\nend area\n" });
    const arena = bench.arena.allocator();
    const root = try folder.dir.realPathFileAlloc(io, ".", arena);
    const path = try std.fs.path.join(arena, &.{ root, "story.krt" });
    const other_path = try std.fs.path.join(arena, &.{ root, "other.krt" });
    bench.service.desk.put(path, story);
    bench.service.desk.put(other_path, "area place\n    | Changed\nend area\n");
    try bench.rest();
    const clerk = &bench.service.clerk;
    const links_count = clerk.server.links_count;
    bench.service.desk.close(other_path);
    try bench.rest();
    try testing.expect(clerk.server.links_count > links_count);
    try testing.expectEqual(1, count_files(bench.service));
    try folder.dir.writeFile(io, .{ .sub_path = "other.krt", .data = "area spot\nend area\n" });
    bench.service.desk.tell(other_path);
    const links_before = clerk.server.links_count;
    try bench.rest();
    try testing.expect(clerk.server.links_count > links_before);
}

fn count_files(service: *const Service) u32 {
    var count: u32 = 0;
    for (service.desk.files) |file| count += @intFromBool(file.is_used);
    return count;
}

/// Waits, as frames do, until `Service.hover` has something to say.
fn wait_for_hover(service: *Service, place: *const boundary.Place) !void {
    for (0..1000) |_| {
        var text: boundary.Bytes = undefined;
        if (service.hover(place, &text) == .found) return;
        try testing.io.sleep(.fromMilliseconds(5), .awake);
    }
    return error.NoAnswer;
}

test "a definition and a layout are waited for" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    const service = bench.service;
    try service.start();
    const path = try bench.path_of(harbour);
    const text = try bench.text_of(harbour);
    const place = try place_in(path, text, "on talk: ");
    try wait_for_hover(service, &place);
    var location: boundary.Location = .{};
    try testing.expectEqual(.found, service.define(&place, &location));
    try testing.expectEqualStrings(path, location.path.slice());
    const start = (try place_in(path, text, "area ")).offset;
    const line = std.mem.countScalar(u8, text[0..start], '\n');
    try testing.expectEqual(line, location.line);
    try testing.expectEqual("area ".len, location.column);

    var formatted: boundary.Bytes = .empty;
    // It has its layout.
    try testing.expectEqual(.nothing, service.format(&place, &formatted));
    const untidy = "character  mara\n| Mara\nend character\n";
    const other: boundary.Place = .{ .path = .of(path), .text = .of(untidy), .offset = 0 };
    try testing.expectEqual(.found, service.format(&other, &formatted));
    const laid_out = "character mara\n    | Mara\nend character\n";
    try testing.expectEqualStrings(laid_out, formatted.slice());
}

test "a folder closes while a story links" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    const service = bench.service;
    try service.start();
    const path = try bench.path_of(harbour);
    const text = try bench.text_of(harbour);
    const place = try place_in(path, text, "on talk: ");
    for (0..20) |round| {
        // From before the link starts to after its end.
        service.desk.put(path, text);
        try testing.io.sleep(.fromMilliseconds(@intCast(140 + round * 2)), .awake);
        service.desk.leave();
    }
    try wait_for_hover(service, &place);
}
