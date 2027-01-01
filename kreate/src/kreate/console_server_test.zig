//! The dev console over a real socket (console_server.zig, spec §11.3.8): a client of its own
//! thread types into the console of a game that plays on, polling once a frame.

const std = @import("std");
const testing = std.testing;
const console_game_test = @import("console_game_test.zig");
const console_server = @import("console_server.zig");
const kreate_testing = @import("testing.zig");
const root = @import("root.zig");

const Console = console_server.Console;
const Game = console_game_test.Game;
const Stream = std.Io.net.Stream;
const io = testing.io;

const frames_max = 10_000;

/// A client that reads until the console ends the connection.
const Client = struct {
    stream: Stream,
    reading: std.Io.Future(void),
    text: [64 * 1024]u8,
    text_bytes: u32,
    ended: std.atomic.Value(bool),

    fn open(client: *Client, console: *const Console) !void {
        const address: std.Io.net.IpAddress = .{ .ip4 = .loopback(console.port()) };
        client.stream = try address.connect(io, .{ .mode = .stream });
        errdefer client.stream.close(io);
        client.text_bytes = 0;
        client.ended = .init(false);
        client.reading = try io.concurrent(read, .{client});
    }

    fn read(client: *Client) void {
        defer client.ended.store(true, .release);
        var reader = client.stream.reader(io, &.{});
        const count = reader.interface.readSliceShort(&client.text) catch return;
        client.text_bytes = @intCast(count);
    }

    fn write(client: *Client, text: []const u8) !void {
        var writer = client.stream.writer(io, &.{});
        try writer.interface.writeAll(text);
    }

    /// What the console sent until it ended the connection.
    fn all(client: *const Client) []const u8 {
        std.debug.assert(client.ended.load(.acquire));
        return client.text[0..client.text_bytes];
    }

    fn close(client: *Client) void {
        client.reading.cancel(io);
        client.stream.close(io);
    }
};

const Bench = struct {
    arena_state: std.heap.ArenaAllocator,
    temporary: testing.TmpDir,
    game: Game,
    console: Console,
    client: Client,

    fn init(bench: *Bench) !void {
        bench.arena_state = .init(testing.allocator);
        errdefer bench.arena_state.deinit();
        bench.temporary = testing.tmpDir(.{});
        errdefer bench.temporary.cleanup();
        bench.game = .{};
        const source = console_game_test.source;
        const arena = bench.arena_state.allocator();
        const linking = try link_source(arena, source);
        const linked = linking.linked.?;
        bench.game.story = try kreate_testing.story_of(arena, linked, bench.game.host());
        bench.console = try .init(testing.allocator, io, bench.game.story, .{
            .directory = bench.temporary.dir,
            .path = ".",
            .linking = linking,
        });
    }

    fn link_source(arena: std.mem.Allocator, source: []const u8) !root.Linking {
        const entries = try arena.dupe(root.File, &.{.{ .path = "story.krt", .bytes = source }});
        return kreate_testing.linking_of(arena, entries);
    }

    fn deinit(bench: *Bench) void {
        bench.console.deinit();
        bench.temporary.cleanup();
        bench.arena_state.deinit();
    }

    fn link_again(bench: *Bench, source: []const u8) !root.Linking {
        const arena = bench.arena_state.allocator();
        const story = bench.game.story;
        const linking = try link_source(arena, source);
        const linked = linking.linked.?;
        const bytes: usize = @intCast(try story.reload_memory_bytes(linked));
        const memory = try arena.alignedAlloc(u8, .fromByteUnits(root.alignment_max), bytes);
        _ = try story.reload(linked, memory, &.{});
        return linking;
    }

    /// The game's loop: a poll and what it asks for, once a frame.
    fn frame(bench: *Bench) !void {
        if (bench.console.poll() == .step) try bench.game.play();
        try io.sleep(.fromMilliseconds(1), .awake);
    }

    fn play_until_ended(bench: *Bench, client: *const Client) !void {
        for (0..frames_max) |_| {
            if (client.ended.load(.acquire)) return;
            try bench.frame();
        }
        return error.TestTimedOut;
    }

    /// Until the console serves a client, or none any more.
    fn play_until_served(bench: *Bench, served: bool) !void {
        for (0..frames_max) |_| {
            if (bench.console.session.served.load(.acquire) == served) return;
            try bench.frame();
        }
        return error.TestTimedOut;
    }

    /// What one client that types `text` and stops there reads.
    fn exchange(bench: *Bench, text: []const u8) ![]const u8 {
        try bench.play_until_served(false);
        const client = &bench.client;
        try client.open(&bench.console);
        defer client.close();
        try client.write(text);
        try client.stream.shutdown(io, .send);
        try bench.play_until_ended(client);
        return client.all();
    }
};

test "§11.3.8: a client types a session into a game that plays" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    const session =
        \\help
        \\send talk(pip)
        \\send near(pip)
        \\1
        \\set tips = 2
        \\set gold = 3
        \\pick 9
        \\pick "Choose"
        \\resume
        \\save-test typed
        \\quit
        \\start stall
        \\
    ;
    try testing.expectEqualStrings(
        \\kreate: the console of '.', 'help' lists the commands
        \\  N                         pick the option N
        \\  pick "TITLE"              pick the option with this title
        \\  start PATH                start a run in an area
        \\  send talk(P), near(P), enter(P), use(P, .item), happen(.item)
        \\                            send an event
        \\  resume                    end the use the run waits on
        \\  set PATH = VALUE          set a variable, or what an extern function gives
        \\  seen PATH                 mark an area, a cue or an option as played
        \\  level PATH                load a level, or none without PATH
        \\  data PATH "tests/FILE"    replace a data file
        \\  language CODE             print in another language, as 'language de'
        \\  seed N                    seed the random streams
        \\  print EXPRESSION          the value of an expression in the story as it stands
        \\  save, load                save the state, and load the last save
        \\  save-test NAME            write the session as the story test tests/NAME.krtest
        \\  quit                      close the connection
        \\started
        \\pip: | A bun is 3, you have 5.
        \\  1 "Buy"
        \\  2 "Choose"
        \\  3 "Leave"
        \\barked
        \\pip: | Buns!
        \\  1 "Buy"
        \\  2 "Choose"
        \\  3 "Leave"
        \\ok
        \\call pay(3)
        \\| 2 left, 0 tipped.
        \\  1 "Choose"
        \\  2 "Leave"
        \\  1 "Choose"
        \\  2 "Leave"
        \\the game gives 'gold'
        \\no option 9: 2 are offered
        \\ok
        \\wait choose()
        \\ok
        \\| You chose bun.
        \\  1 "Leave"
        \\saved tests/typed.krtest
        \\
    , try bench.exchange(session));
    const path = "tests/typed.krtest";
    const arena = bench.arena_state.allocator();
    const saved = try bench.temporary.dir.readFileAlloc(io, path, arena, .unlimited);
    try testing.expect(std.mem.indexOf(u8, saved, "pick \"Choose\"\n") != null);
}

test "§11.3.8: a poll says how the game goes on, and what it does is sent" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    const client = &bench.client;
    try client.open(&bench.console);
    defer client.close();
    const session = bench.console.session;
    const lines = [_][]const u8{ "help\n", "set tips = 2\n", "send near(pip)\n", "start stall\n" };
    const acts = [_]console_server.Acted{ .nothing, .changed, .barked, .step };
    try client.write("help\r\n\n");
    for (lines, acts) |line, act| {
        try client.write(line);
        var acted: console_server.Acted = .nothing;
        for (0..frames_max) |_| {
            acted = bench.console.poll();
            if (acted != .nothing) break;
            if (act == .nothing) break;
            try io.sleep(.fromMilliseconds(1), .awake);
        }
        try testing.expectEqual(act, acted);
    }
    // A line waits as long as the run plays.
    try client.write("pick 3\n");
    for (0..20) |_| try bench.frame();
    try testing.expect(!session.console.settled);
    try bench.game.play();
    try client.write("quit\n");
    try bench.play_until_ended(client);
    try testing.expect(bench.game.story.idle());
    try testing.expect(std.mem.endsWith(u8, client.all(), "  3 \"Leave\"\nok\nended\n"));
}

test "§11.3.8: one client at a time, and a new one after a connection dropped" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    {
        const first = &bench.client;
        try first.open(&bench.console);
        defer first.close();
        try first.write("start stall\npick");
        try bench.play_until_served(true);
        const second = try bench.arena_state.allocator().create(Client);
        try second.open(&bench.console);
        defer second.close();
        try bench.play_until_ended(second);
        try testing.expectEqualStrings("kreate: another client has the console\n", second.all());
        for (0..frames_max) |_| {
            if (!bench.game.story.idle() and bench.console.session.console.settled) break;
            try bench.frame();
        }
    }
    try testing.expectEqualStrings(
        \\kreate: the console of '.', 'help' lists the commands
        \\  1 "Buy"
        \\  2 "Choose"
        \\  3 "Leave"
        \\ok
        \\ended
        \\
    , try bench.exchange("pick 3\n"));
    // The console follows a story that reloads, and another one it is given.
    const arena = bench.arena_state.allocator();
    const source = console_game_test.source;
    _ = try bench.exchange("start stall\n");
    _ = try bench.exchange("print tips\n");
    const linking = try bench.link_again(source);
    try testing.expectStringEndsWith(
        try bench.exchange("print tips + 1\n"),
        "the story was linked again, and its console wasn't given that link\n",
    );
    bench.console.set_linking(linking);
    try testing.expectStringEndsWith(try bench.exchange("print tips + 1\n"), "\n1\n");
    try testing.expectEqualStrings(
        \\kreate: the console of '.', 'help' lists the commands
        \\  1 "Buy"
        \\  2 "Choose"
        \\  3 "Leave"
        \\ok
        \\wait choose()
        \\ok
        \\| You chose bun.
        \\  1 "Buy"
        \\  2 "Leave"
        \\saved tests/early.krtest
        \\
    , try bench.exchange("2\nresume\nsave-test early\n"));
    bench.game.story = try kreate_testing.story_from(arena, source, bench.game.host());
    try bench.console.attach(bench.game.story);
    try testing.expectEqualStrings(
        \\kreate: the console of '.', 'help' lists the commands
        \\ok
        \\pip: | A bun is 3, you have 5.
        \\  1 "Buy"
        \\  2 "Choose"
        \\  3 "Leave"
        \\
    , try bench.exchange("start stall\n"));
}

test "§11.3.8: what is no console command, or not a whole line, never runs" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    const long: [5000]u8 = @splat('s');
    const greeting = "kreate: the console of '.', 'help' lists the commands\n";
    for ([_][]const u8{
        "GET / HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\nstart stall\n",
        "POST / HTTP/1.1\r\nContent-Length: 12\r\n\r\nstart stall\n",
        "start stall",
        "help" ++ long ++ "\nstart stall\n",
        "\n\n",
        "",
    }) |text| {
        _ = try bench.exchange(text);
        try testing.expect(bench.game.story.idle());
    }
    try testing.expectEqualStrings(greeting, try bench.exchange("start stall"));
    try testing.expect(bench.game.story.idle());
}

test "§11.3.8: a client that doesn't read is dropped, and the game never waits" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    const address: std.Io.net.IpAddress = .{ .ip4 = .loopback(bench.console.port()) };
    const stream = try address.connect(io, .{ .mode = .stream });
    defer stream.close(io);
    const session = bench.console.session;
    try bench.play_until_served(true);
    for (0..frames_max) |_| {
        if (session.connected) break;
        try bench.frame();
    }
    for (0..frames_max) |_| {
        if (!session.connected) break;
        try session.text.splatByteAll('.', 200 * 1024);
        try bench.frame();
    } else return error.TestTimedOut;
    try bench.play_until_served(false);
    _ = try bench.exchange("start stall\n");
    try testing.expect(!bench.game.story.idle());
}

test "§11.3.8: the console ends while a client is connected, and one types" {
    for (0..20) |round| {
        var bench: Bench = undefined;
        try bench.init();
        const client = &bench.client;
        try client.open(&bench.console);
        for (0..20) |_| try client.write("help\nhelp\nset tips = 1\n");
        for (0..round) |_| try bench.frame();
        bench.deinit();
        client.close();
    }
}
