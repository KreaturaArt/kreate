//! Ziggy's own language server, `ziggy lsp`, as kreate's knows it (spec §11.5.6): what is to be
//! written to it and what came from it, which open files it has, which requests wait for its
//! answer, and what it said of each file. It is no process: the command runs that
//! (cli/ziggy_process.zig) and carries the bytes, and a test plays it (transcript.zig).
//!
//! One process serves documents and schemas alike, so a document is checked against the schema
//! as the editor has it. What the server does with all this is in forwarding.zig.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const kreate_data = @import("kreate_data");
const lsp = @import("lsp");
const limits = @import("limits.zig");
const Inbox = @import("inbox.zig").Inbox;
const TextStore = @import("text_store.zig").TextStore;

const Carver = compiler.memory_carver.Carver;
const Id = lsp.JsonRPCMessage.ID;
const documents_max = limits.documents_max;

/// The number of the request that starts a process's session.
pub const initialize_number: u32 = 1;

pub const State = enum {
    /// Not needed before the next change: no Ziggy file was opened yet, or it ended too often
    /// with those that are open.
    idle,
    /// To be started.
    wanted,
    /// Started, but `initialize` isn't answered yet.
    starting,
    ready,
    /// It can't be started.
    gone,
};

/// What Ziggy's server knows of an open file.
pub const Copy = enum {
    /// It isn't Ziggy's, or not open.
    none,
    /// To be opened there.
    unsent,
    /// Opened there, with a text from before the last change.
    stale,
    current,
};

/// The requests that are passed on.
pub const Method = enum {
    @"textDocument/completion",
    @"textDocument/definition",
    @"textDocument/formatting",
    @"textDocument/hover",
};

/// A request that the editor waits for.
pub const Request = struct {
    method: Method,
    /// The open file, and the place in it, which formatting has no use for.
    slot: u32,
    position: lsp.types.Position,
    /// Its number there, once it was sent.
    number: ?u32,
    id: EditorId,
};

/// The editor's ID of a request, which outlives its message.
pub const EditorId = struct {
    number: i64 = 0,
    text: [text_bytes_max]u8 = undefined,
    text_len: ?u8 = null,

    /// Longer than any editor's.
    pub const text_bytes_max = 128;

    /// Null for an ID that is too long to keep.
    pub fn of(id: Id) ?EditorId {
        switch (id) {
            .number => |number| return .{ .number = number },
            .string => |string| {
                if (string.len > text_bytes_max) return null;
                var kept: EditorId = .{ .text_len = @intCast(string.len) };
                @memcpy(kept.text[0..string.len], string);
                return kept;
            },
        }
    }

    pub fn get(kept: *const EditorId) Id {
        const len = kept.text_len orelse return .{ .number = kept.number };
        return .{ .string = kept.text[0..len] };
    }
};

pub const Ziggy = struct {
    state: State = .idle,
    /// Since the last change of an open Ziggy file.
    starts_count: u32 = 0,
    /// What came from it.
    inbox: Inbox,
    /// What is to be written to it: `outbox[outbox_start..outbox_end]`.
    outbox: []u8,
    outbox_start: u32 = 0,
    outbox_end: u32 = 0,
    /// The number of the next request; `initialize` is each process's first.
    number_next: u32 = initialize_number + 1,
    copies: [documents_max]Copy = @splat(.none),
    requests: [limits.ziggy_requests_max]?Request = @splat(null),
    /// What it last said of each open file: the JSON of a list, or nothing for an empty one.
    lists: TextStore(documents_max),
    /// Whether the editor shows a list of an open file that no open story knows of.
    is_shown: [documents_max]bool = @splat(false),

    pub const Buffers = struct {
        inbox: []u8,
        outbox: []u8,
        lists: []u8,

        pub fn carve(carver: *Carver) Buffers {
            return .{
                .inbox = carver.take(u8, Inbox.buffer_bytes),
                .outbox = carver.take(u8, limits.ziggy_outbox_bytes),
                .lists = carver.take(u8, documents_max * limits.ziggy_list_bytes_max),
            };
        }
    };

    pub fn init(buffers: Buffers) Ziggy {
        assert(buffers.outbox.len == limits.ziggy_outbox_bytes);
        return .{
            .inbox = .init(buffers.inbox),
            .outbox = buffers.outbox,
            .lists = .init(buffers.lists),
        };
    }

    pub fn is_running(ziggy: *const Ziggy) bool {
        return ziggy.state == .starting or ziggy.state == .ready;
    }

    /// The bytes to write to it next, which hold until something is added.
    pub fn unwritten(ziggy: *const Ziggy) []const u8 {
        assert(ziggy.outbox_start <= ziggy.outbox_end);
        return ziggy.outbox[ziggy.outbox_start..ziggy.outbox_end];
    }

    /// Says that the first `count` of `unwritten` were written.
    pub fn written(ziggy: *Ziggy, count: u32) void {
        assert(count <= ziggy.unwritten().len);
        ziggy.outbox_start += count;
        if (ziggy.outbox_start == ziggy.outbox_end) {
            ziggy.outbox_start = 0;
            ziggy.outbox_end = 0;
        }
    }

    /// Where a message goes that is to be written, with `spare` bytes left after it. `add` takes
    /// it once it is whole, so one that there is no room for never comes in part.
    pub fn writer(ziggy: *Ziggy, spare: u32) std.Io.Writer {
        assert(ziggy.is_running());
        const waiting = ziggy.unwritten();
        @memmove(ziggy.outbox[0..waiting.len], waiting);
        ziggy.outbox_start = 0;
        ziggy.outbox_end = @intCast(waiting.len);
        const room = ziggy.outbox[waiting.len..];
        return .fixed(room[0..room.len -| spare]);
    }

    pub fn add(ziggy: *Ziggy, message: *const std.Io.Writer) void {
        assert(ziggy.outbox_start == 0);
        assert(message.buffer.ptr == ziggy.outbox[ziggy.outbox_end..].ptr);
        ziggy.outbox_end += @intCast(message.end);
    }

    /// Keeps a request of the editor's; false when there is no room for one more.
    pub fn add_request(ziggy: *Ziggy, request: Request) bool {
        assert(request.number == null);
        assert(ziggy.copies[request.slot] != .none);
        for (&ziggy.requests) |*place| {
            if (place.* != null) continue;
            place.* = request;
            return true;
        }
        return false;
    }

    /// Takes the request that was sent with `number`.
    pub fn take_request(ziggy: *Ziggy, number: u32) ?Request {
        for (&ziggy.requests) |*place| {
            const request = place.* orelse continue;
            if (request.number != number) continue;
            place.* = null;
            return request;
        }
        return null;
    }

    /// Notes that a file changed that it is there for: it may be started again.
    pub fn want(ziggy: *Ziggy) void {
        ziggy.starts_count = 0;
        if (ziggy.state == .idle) ziggy.state = .wanted;
    }

    /// Readies it for a new process, which knows nothing. What the last one said of the files
    /// stands until this one says it again.
    pub fn start(ziggy: *Ziggy) void {
        assert(ziggy.state == .wanted);
        assert(ziggy.starts_count < limits.ziggy_starts_max);
        ziggy.state = .starting;
        ziggy.starts_count += 1;
        ziggy.inbox = .init(ziggy.inbox.buffer);
        ziggy.outbox_start = 0;
        ziggy.outbox_end = 0;
        ziggy.number_next = initialize_number + 1;
        for (&ziggy.copies) |*copy| {
            if (copy.* != .none) copy.* = .unsent;
        }
        // None waits for an answer of the last process.
        for (ziggy.requests) |place| {
            if (place) |request| assert(request.number == null);
        }
    }
};

/// More brackets in one another than any document has.
const brackets_max = 64;

/// Whether byte `offset` of the document `text` is in a map, but in no struct or list there:
/// at a key, say. Ziggy's server (v0.3.0) crashes on a completion there, where it has none.
pub fn is_in_map(text: []const u8, offset: u32) bool {
    assert(offset <= text.len);
    var tokenizer: kreate_data.tokenizer.Tokenizer = .init(text);
    // The brackets that are open, and which of them are maps'.
    var maps: std.StaticBitSet(brackets_max) = .empty;
    var depth: u32 = 0;
    // Every token takes a byte at least.
    for (0..text.len + 1) |_| {
        const token = tokenizer.next();
        if (token.tag == .end_of_file or token.start > offset) break;
        switch (token.tag) {
            .brace_left, .dot_brace_left, .bracket_left, .union_case => {
                if (depth == brackets_max) return true;
                maps.setValue(depth, token.tag == .brace_left);
                depth += 1;
            },
            .brace_right, .bracket_right, .paren_right => {
                if (token.start < offset) depth -|= 1;
            },
            else => {},
        }
    } else unreachable;
    return depth > 0 and maps.isSet(depth - 1);
}

test "a place is in a map until something with parts of its own starts" {
    const text =
        \\// {
        \\{ "a{": .{ .b = [1], .c = .d({}) }, "e": .f }
    ;
    const map =
        \\mmmmmmmm.....................mm...mmmmmmmmmmm
    ;
    const line_start = 5;
    for (map, line_start..) |mark, offset| {
        errdefer std.debug.print("at {d}\n", .{offset});
        try std.testing.expectEqual(mark == 'm', is_in_map(text, @intCast(offset)));
    }
    try std.testing.expect(!is_in_map(text, 3));
    try std.testing.expect(!is_in_map(text, text.len));
    try std.testing.expect(!is_in_map("}}", 1));
}

test "what waits to be written keeps its order, and a message never comes in part" {
    const gpa = std.testing.allocator;
    var carver: Carver = .counting_only;
    _ = Ziggy.Buffers.carve(&carver);
    const alignment: std.mem.Alignment = comptime .fromByteUnits(8);
    const memory = try gpa.alignedAlloc(u8, alignment, @intCast(carver.used));
    defer gpa.free(memory);
    carver = .init(memory);
    var ziggy: Ziggy = .init(.carve(&carver));
    ziggy.state = .wanted;
    ziggy.start();
    try add_json(&ziggy, "{}");
    try add_json(&ziggy, "[1]");
    try std.testing.expectEqualStrings(
        "Content-Length: 2\r\n\r\n{}Content-Length: 3\r\n\r\n[1]",
        ziggy.unwritten(),
    );
    ziggy.written(23);
    try add_json(&ziggy, "[2]");
    try std.testing.expectEqualStrings(
        "Content-Length: 3\r\n\r\n[1]Content-Length: 3\r\n\r\n[2]",
        ziggy.unwritten(),
    );
    const long = try gpa.alloc(u8, limits.ziggy_outbox_bytes - 48);
    defer gpa.free(long);
    @memset(long, ' ');
    try std.testing.expectError(error.WriteFailed, add_json(&ziggy, long));
    try std.testing.expectEqual(48, ziggy.unwritten().len);
    ziggy.written(48);
    try std.testing.expectEqual(0, ziggy.unwritten().len);
}

fn add_json(ziggy: *Ziggy, json: []const u8) !void {
    var writer = ziggy.writer(0);
    try lsp.writeJsonMessage(&writer, json);
    ziggy.add(&writer);
}

test "an editor's ID is kept, whether it is a number or a text" {
    for ([_]Id{ .{ .number = -3 }, .{ .string = "" }, .{ .string = "a-7" } }) |id| {
        const kept = EditorId.of(id).?;
        try std.testing.expectEqualDeep(id, kept.get());
    }
    try std.testing.expectEqual(null, EditorId.of(.{ .string = &@as([129]u8, @splat(32)) }));
}
