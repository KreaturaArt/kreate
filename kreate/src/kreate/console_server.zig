//! A dev build's console (spec §11.3.8): the console of §11.4.3 over TCP on 127.0.0.1, while
//! the real game plays. The game polls it once a frame, as it polls a `Watcher`; a writer
//! connects with any tool, `nc 127.0.0.1 PORT`, and types commands in plain lines of UTF-8.
//!
//! Tasks of `std.Io` read and write the socket; what they hand over goes through queues, so
//! a poll never waits and the story is only touched by the thread that polls. One
//! connection is served at a time, and a client that doesn't read is dropped.
//!
//! It listens on the loopback address alone. A web page can still make a browser connect
//! there, so a connection whose first line is no console command, as an HTTP request's
//! isn't, is closed at once, and nothing of it runs.
//!
//! It allocates, unlike the rest of this module: it is for dev builds, and a build that
//! doesn't use it compiles none of it.

const std = @import("std");
const assert = std.debug.assert;
const console_module = @import("console.zig");
const krtest_read = @import("krtest_read.zig");
const Linking = @import("link.zig").Linking;
const PackSource = @import("languages.zig").PackSource;
const krtest_run = @import("krtest_run.zig");
const story_module = @import("story.zig");

const Allocator = std.mem.Allocator;
const Stream = std.Io.net.Stream;
const Story = story_module.Story;

const line_bytes_max = krtest_read.line_bytes_max;
const events_max = 16;
/// What the story does between two polls, and what a client hasn't read yet, at most.
const text_bytes_max = 256 * 1024;

pub const Options = struct {
    /// 0 takes a free one, so two games that run don't collide: `port` says which.
    port: u16 = 0,
    /// The story's folder, or its one script, under `directory`, which stays open as long as
    /// the console is used: `save-test` writes there and `data` reads there.
    directory: std.Io.Dir,
    path: []const u8,
    /// Where `language` finds the packs the game loaded, or makes; without it a typed
    /// `language` only goes back to the source language.
    packs: ?PackSource = null,
    /// The link of the story, which `print` evaluates in; without it a typed `print` is refused.
    /// A reload brings another one: `Console.set_linking`.
    linking: ?Linking = null,
};

pub const Error = Allocator.Error || std.Io.net.IpAddress.ListenError || std.Io.ConcurrentError;

/// What a typed command did, which the game goes on with as after a call of its own.
pub const Acted = enum {
    nothing,
    /// The run has steps to play: step on, as after a pick or an event that started one.
    step,
    /// The story barked: its lines are the run's `bark`.
    barked,
    /// A variable, the level or the menu that waits may be another: show them again.
    changed,
};

pub const Console = struct {
    session: *Session,

    /// Listens, and follows `story`, just made; `attach` follows another one after it.
    pub fn init(
        allocator: Allocator,
        io: std.Io,
        story: *Story,
        options: Options,
    ) Error!Console {
        assert(options.path.len > 0);
        const session = try allocator.create(Session);
        errdefer allocator.destroy(session);
        session.* = .{ .allocator = allocator, .io = io, .options = options };
        session.events = .init(&session.events_buffer);
        session.saved = try allocator.alloc(u8, @intCast(Story.memory_bytes(story.linked)));
        errdefer allocator.free(session.saved);
        session.follow(story);
        const address: std.Io.net.IpAddress = .{ .ip4 = .loopback(options.port) };
        session.server = try address.listen(io, .{});
        errdefer session.server.deinit(io);
        try session.tasks.concurrent(io, accept, .{session});
        return .{ .session = session };
    }

    /// Ends the connection and stops listening. The story goes on without an observer.
    pub fn deinit(console: *Console) void {
        const session = console.session;
        const io = session.io;
        session.console.runner.story.observer = null;
        // Its tasks see from the closed queue that the console ends.
        session.events.close(io);
        session.tasks.cancel(io);
        if (session.served.load(.acquire)) session.stream.close(io);
        session.server.deinit(io);
        session.allocator.free(session.saved);
        session.console.deinit();
        session.allocator.destroy(session);
        console.* = undefined;
    }

    /// The port it listens on.
    pub fn port(console: *const Console) u16 {
        return console.session.server.socket.address.getPort();
    }

    /// Follows `story` from now on, a new one: `save-test` writes what is done since.
    pub fn attach(console: *Console, story: *Story) Allocator.Error!void {
        const session = console.session;
        const bytes: usize = @intCast(Story.memory_bytes(story.linked));
        if (session.saved.len < bytes) {
            const saved = try session.allocator.alloc(u8, bytes);
            session.allocator.free(session.saved);
            session.saved = saved;
        }
        session.console.deinit();
        session.follow(story);
    }

    /// Gives the console the link that the story was reloaded with.
    pub fn set_linking(console: *Console, linking: Linking) void {
        const session = console.session;
        session.options.linking = linking;
        session.console.linking = linking;
    }

    /// Runs the next line typed, if one came, and sends what the story did since the last
    /// poll. It never waits, and may be called every frame, between two steps. A line typed
    /// while a run plays waits until the run waits for a pick or a `resume`, or ends.
    pub fn poll(console: *Console) Acted {
        const session = console.session;
        assert(!session.console.runner.story.run.stepping);
        const acted = session.take_events();
        session.send();
        if (session.leaving and session.connected) {
            session.outbox.close(session.io);
            session.connected = false;
        }
        return acted;
    }
};

const Line = struct {
    bytes: [line_bytes_max]u8,
    count: u32,

    fn slice(line: *const Line) []const u8 {
        return line.bytes[0..line.count];
    }
};

const Event = union(enum) {
    opened,
    line: Line,
    /// The client sends no more lines, but may still read, as one fed from a pipe does.
    ended,
    /// Nothing is read or written any more.
    closed,
};

/// What the poll and the tasks share, in place: the console's story points at it.
const Session = struct {
    allocator: Allocator,
    io: std.Io,
    options: Options,
    server: std.Io.net.Server = undefined,
    tasks: std.Io.Group = .init,
    /// From the tasks to the poll.
    events: std.Io.Queue(Event) = undefined,
    events_buffer: [events_max]Event = undefined,
    /// From the poll to the client, made anew for each.
    outbox: std.Io.Queue(u8) = undefined,
    outbox_buffer: [text_bytes_max]u8 = undefined,
    /// A connection is served, from its accept until the poll takes its end and closes
    /// `stream`, so the poll may shut it down until then.
    served: std.atomic.Value(bool) = .init(false),
    stream: Stream = undefined,

    // The poll's own.
    console: console_module.Console = undefined,
    text: std.Io.Writer = undefined,
    text_buffer: [text_bytes_max]u8 = undefined,
    saved: []u8 = &.{},
    connected: bool = false,
    /// The connection ends once what was written is sent.
    leaving: bool = false,
    /// A line, or the lines' end, that waits for the run to wait or end.
    pending: ?Event = null,

    fn follow(session: *Session, story: *Story) void {
        const options = &session.options;
        const allocator = session.allocator;
        session.text = .fixed(&session.text_buffer);
        session.console.init(.{
            .story = story,
            .plays = .game,
            .folder = .of(session.io, options.directory, options.path, allocator),
            .saved = session.saved,
            .packs = options.packs,
            .linking = options.linking,
            .out = &session.text,
        });
        session.console.attach();
    }

    fn take_events(session: *Session) Acted {
        for (0..events_max) |_| {
            if (session.pending) |*waiting| {
                if (!session.console.settled) return .nothing;
                defer session.pending = null;
                if (waiting.* == .line) return session.run_typed(waiting.line.slice());
                assert(waiting.* == .ended);
                session.leaving = true;
                return .nothing;
            }
            var event: [1]Event = undefined;
            // Nothing cancels the game's thread here, and a queue is closed at the end only.
            const count = session.events.getUncancelable(session.io, &event, 0) catch 0;
            if (count == 0) return .nothing;
            switch (event[0]) {
                .opened => {
                    assert(!session.connected);
                    session.connected = true;
                    session.leaving = false;
                    // What was done while nobody read it.
                    session.text.end = 0;
                    session.console.write_failed = false;
                    session.greet() catch {};
                },
                .line, .ended => session.pending = event[0],
                .closed => {
                    session.connected = false;
                    session.stream.close(session.io);
                    session.served.store(false, .release);
                },
            }
        }
        return .nothing;
    }

    fn greet(session: *Session) std.Io.Writer.Error!void {
        const path = session.options.path;
        const out = &session.text;
        try out.print("kreate: the console of '{s}', 'help' lists the commands\n", .{path});
        if (session.console.settled) try session.console.write_waiting();
    }

    fn run_typed(session: *Session, line: []const u8) Acted {
        if (std.mem.eql(u8, line, "help")) {
            session.text.writeAll(console_module.help) catch {};
            session.text.writeAll("  quit                      close the connection\n") catch {};
            return .nothing;
        }
        if (std.mem.eql(u8, line, "quit")) {
            session.leaving = true;
            return .nothing;
        }
        const console = &session.console;
        const did = console.run_line(line) catch Did: {
            // The text is full: `send` says so.
            console.write_failed = true;
            break :Did .acted;
        };
        if (did != .acted) return .nothing;
        if (!console.settled) return .step;
        return if (console.barked) .barked else .changed;
    }

    /// Hands what was written to the client's task, or drops a client that doesn't read.
    fn send(session: *Session) void {
        const text = session.text.buffered();
        defer session.text.end = 0;
        const console = &session.console;
        const cut = console.write_failed;
        console.write_failed = false;
        if (!session.connected or text.len == 0) return;
        const io = session.io;
        const sent = session.outbox.putUncancelable(io, text, 0) catch return;
        if (sent < text.len) {
            // Its writer waits for a client that doesn't read.
            session.outbox.close(io);
            session.stream.shutdown(io, .both) catch {};
            session.connected = false;
            return;
        }
        const note = "more came between two polls than the console keeps\n";
        if (cut) _ = session.outbox.putUncancelable(io, note, 0) catch 0;
    }
};

/// Accepts connections for as long as the console is there.
fn accept(session: *Session) std.Io.Cancelable!void {
    const io = session.io;
    while (true) {
        const stream = session.server.accept(io) catch |failure| switch (failure) {
            error.Canceled => return error.Canceled,
            else => {
                // Too many open files, say: the game plays on, and it may pass.
                try io.sleep(.fromMilliseconds(200), .awake);
                continue;
            },
        };
        if (session.served.load(.acquire)) {
            refuse(io, stream, "kreate: another client has the console\n");
            continue;
        }
        session.outbox = .init(&session.outbox_buffer);
        session.stream = stream;
        session.served.store(true, .release);
        session.tasks.concurrent(io, serve, .{session}) catch {
            session.served.store(false, .release);
            refuse(io, stream, "kreate: no thread is left to serve the console\n");
        };
    }
}

fn refuse(io: std.Io, stream: Stream, message: []const u8) void {
    defer stream.close(io);
    // A new connection's buffer holds it.
    var writer = stream.writer(io, &.{});
    writer.interface.writeAll(message) catch {};
}

/// Reads the client's lines, while a task of its own writes to it, until both end. The poll
/// closes the socket.
fn serve(session: *Session) std.Io.Cancelable!void {
    const io = session.io;
    const events = &session.events;
    // Nothing is put once the console ends, which closes the queue: there is no poll then.
    defer events.putOneUncancelable(io, .closed) catch {};
    events.putOneUncancelable(io, .opened) catch return;
    var writing = io.concurrent(write_outbox, .{session}) catch return;
    read_lines(session) catch |failure| switch (failure) {
        // Its last line may still have something to say.
        error.EndOfStream => {},
        // No client of the console, or a broken connection.
        else => session.outbox.close(io),
    };
    if (events.putOneUncancelable(io, .ended)) {
        writing.await(io);
    } else |_| {
        writing.cancel(io);
    }
}

const Reading = error{ NoCommand, Canceled, Closed } || std.Io.Reader.DelimiterError;

fn read_lines(session: *Session) Reading!void {
    const io = session.io;
    var buffer: [line_bytes_max + 2]u8 = undefined;
    var reader = session.stream.reader(io, &buffer);
    var first = true;
    while (true) {
        // A line without its end never runs: the connection may have broken within it.
        const taken = try reader.interface.takeDelimiterInclusive('\n');
        const trimmed = std.mem.trim(u8, taken, " \t\r\n");
        if (trimmed.len == 0) continue;
        if (trimmed.len > line_bytes_max) return error.StreamTooLong;
        if (first and !is_command(trimmed)) return error.NoCommand;
        first = false;
        var line: Line = .{ .bytes = undefined, .count = @intCast(trimmed.len) };
        @memcpy(line.bytes[0..trimmed.len], trimmed);
        try session.events.putOne(io, .{ .line = line });
    }
}

fn is_command(line: []const u8) bool {
    if (console_module.is_number(line)) return true;
    if (std.mem.eql(u8, line, "help") or std.mem.eql(u8, line, "quit")) return true;
    if (std.mem.startsWith(u8, line, "print ")) return true;
    return krtest_read.names_command(line);
}

/// Writes what the poll sends until the outbox is closed and empty, then ends the
/// connection, so that its reader ends too.
fn write_outbox(session: *Session) void {
    const io = session.io;
    const stream = session.stream;
    defer stream.shutdown(io, .both) catch {};
    var buffer: [4096]u8 = undefined;
    var writer = stream.writer(io, &.{});
    while (true) {
        const count = session.outbox.get(io, &buffer, 1) catch return;
        writer.interface.writeAll(buffer[0..count]) catch return;
    }
}
