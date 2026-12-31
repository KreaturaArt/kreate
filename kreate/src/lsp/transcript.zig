//! Transcripts of an editor and the server, `test/lsp/*.lsptest`: a tool file of kreate's own
//! tests, not part of the language. Each line says what it is by how it starts, and one that
//! starts with a space goes on with the line before:
//!
//!     # A comment.
//!     story ../samples/cabin        the story's folder, from the package's
//!     file fair/fair.krt            or a file of a story made for this transcript, with
//!     | # fair                      its lines
//!     > {"method":"initialized"}    the editor sends a message
//!     < {"id":1,"result":null}      the server sends this one next
//!     << {"method":"a"}             and the messages of such lines in any order
//!     << {"method":"b"}
//!
//!     wait 150                      so many milliseconds pass
//!     delete fair/fair.krt          a file is gone from the disk
//!     links 1                       so often stories were linked since the last such line
//!     open $root/a/ $root/b.krt     the stories that are open: folders and scripts
//!
//! A `file` after the first message changes the file on the disk. `$root` is the URI of the
//! story's folder, and in `open` its path; the string "$text/PATH" is what the story's file at
//! PATH says. `"jsonrpc":"2.0"` is left out of the messages. One of
//! the server's must be the one expected, its fields in the order the server writes them, and
//! none may come that isn't expected.

const std = @import("std");
const assert = std.debug.assert;
const lsp = @import("lsp");

const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;

const root_name = "$root";
const text_name = "\"$text/";
const text_bytes_max = 1024 * 1024;
const version_field = "\"jsonrpc\":\"2.0\",";
const quiet_wish = ",\"experimental\":{\"kreate\":{\"quiet\":true}}";

const Kind = enum {
    story,
    file,
    sent,
    expected,
    expected_any_order,
    wait,
    delete,
    links,
    open,

    /// How a line of each starts, a longer start before one it starts with.
    const starts = [_]struct { []const u8, Kind }{
        .{ "story ", .story },
        .{ "file ", .file },
        .{ "> ", .sent },
        .{ "<< ", .expected_any_order },
        .{ "< ", .expected },
        .{ "wait ", .wait },
        .{ "delete ", .delete },
        .{ "links ", .links },
        .{ "open ", .open },
    };
};

const Step = struct {
    kind: Kind,
    line: u32,
    /// Without its start, and with the lines that go on with it.
    text: []const u8,
};

pub const Error = error{
    /// Not a transcript, or not what the server said: `report` has the line and why.
    TranscriptFailed,
};

/// Plays the transcript `text`, called `name` in the report, to the server of `session`: one in
/// the test itself (test_session.zig) or a program of its own (wasi_test.zig). Without a `story`
/// of its own, the story's files are written into `folder`.
pub fn play(
    session: anytype,
    arena: Allocator,
    name: []const u8,
    text: []const u8,
    folder: std.Io.Dir,
    report: *Writer,
) !void {
    assert(name.len > 0);
    var player: Player(@TypeOf(session)) = .{
        .session = session,
        .arena = arena,
        .name = name,
        .folder = folder,
        .report = report,
    };
    const steps = try player.read_steps(text);
    // A session may start its server for the folder it is given, so it is given one once.
    if (steps.len == 0 or steps[0].kind != .story) try player.set_root(folder);
    var index: u32 = 0;
    // Each turn takes one step at least.
    while (index < steps.len) {
        const taken = try player.take_step(steps[index..]);
        assert(taken > 0);
        index += taken;
    }
    try player.expect_silence(player.last_line);
}

/// Messages of the server's, and how many a step took.
const Received = struct {
    messages: std.ArrayList([]const u8) = .empty,
    index: u32 = 0,

    fn waiting(received: *const Received) [][]const u8 {
        return received.messages.items[received.index..];
    }

    fn next(received: *Received) ?[]const u8 {
        if (received.waiting().len == 0) return null;
        defer received.index += 1;
        return received.waiting()[0];
    }
};

fn Player(comptime SessionPointer: type) type {
    return struct {
        const Self = @This();

        session: SessionPointer,
        arena: Allocator,
        name: []const u8,
        folder: std.Io.Dir,
        report: *Writer,
        /// The URI of the story's folder.
        root: []const u8 = "",
        /// The sample's folder of a `story`, or else the one of its own.
        sample: ?[]const u8 = null,
        received: Received = .{},
        last_line: u32 = 1,
        /// The server's count of links at the last `links`.
        links_count: u64 = 0,

        fn read_steps(player: *Self, text: []const u8) ![]const Step {
            var steps: std.ArrayList(Step) = .empty;
            var lines = std.mem.splitScalar(u8, text, '\n');
            var number: u32 = 0;
            while (lines.next()) |line| {
                number += 1;
                if (line.len == 0 or line[0] == '#') continue;
                player.last_line = number;
                if (line[0] == ' ' or line[0] == '|') {
                    const step = if (steps.items.len > 0) &steps.items[steps.items.len - 1] else {
                        return player.fail(number, "goes on with no line", .{});
                    };
                    if ((line[0] == '|') != (step.kind == .file)) {
                        return player.fail(number, "'|' is for the lines of a file", .{});
                    }
                    const rest = if (std.mem.startsWith(u8, line, "| ")) line[2..] else line[1..];
                    step.text = try std.mem.concat(player.arena, u8, &.{ step.text, "\n", rest });
                    continue;
                }
                const kind, const rest = start_of(line) orelse {
                    return player.fail(number, "no line of a transcript's: '{s}'", .{line});
                };
                try steps.append(player.arena, .{ .kind = kind, .line = number, .text = rest });
            }
            return steps.items;
        }

        fn start_of(line: []const u8) ?struct { Kind, []const u8 } {
            for (Kind.starts) |start| {
                const prefix, const kind = start;
                if (std.mem.startsWith(u8, line, prefix)) return .{ kind, line[prefix.len..] };
            }
            return null;
        }

        fn set_root(player: *Self, folder: std.Io.Dir) !void {
            const path = try player.session.open_folder(player.arena, folder);
            assert(path.len > 0 and path[0] == '/');
            player.root = try std.fmt.allocPrint(player.arena, "file://{s}", .{path});
        }

        /// Does the first of `steps`, or several that go together: how many it took.
        fn take_step(player: *Self, steps: []const Step) !u32 {
            const step = steps[0];
            switch (step.kind) {
                .story => {
                    const io = player.session.io;
                    var folder = try std.Io.Dir.cwd().openDir(io, step.text, .{});
                    defer folder.close(io);
                    try player.set_root(folder);
                    player.sample = step.text;
                },
                .file => try player.write_file(&step),
                .sent => {
                    try player.expect_silence(step.line);
                    try player.send(try player.message(&step));
                },
                .expected => try player.expect_next(&step),
                .expected_any_order => return player.expect_any_order(steps),
                .wait => {
                    try player.expect_silence(step.line);
                    const milliseconds = std.fmt.parseUnsigned(u32, step.text, 10) catch {
                        return player.fail(step.line, "no time: '{s}'", .{step.text});
                    };
                    player.session.out.clearRetainingCapacity();
                    try player.session.wait(milliseconds);
                    try player.take_sent();
                },
                .delete => try player.folder.deleteFile(player.session.io, step.text),
                .links, .open => try player.expect_state(&step),
            }
            return 1;
        }

        fn expect_next(player: *Self, step: *const Step) !void {
            const expected = try player.message(step);
            const sent = player.received.next() orelse {
                const format = "the server sent nothing instead of\n  {s}";
                return player.fail(step.line, format, .{expected});
            };
            if (std.mem.eql(u8, expected, sent)) return;
            return player.fail(step.line, "expected\n  {s}\nbut the server sent\n  {s}", .{
                expected, sent,
            });
        }

        fn write_file(player: *Self, step: *const Step) !void {
            const path_end = std.mem.indexOfScalar(u8, step.text, '\n') orelse step.text.len;
            const path = step.text[0..path_end];
            const io = player.session.io;
            if (std.fs.path.dirname(path)) |parent| try player.folder.createDirPath(io, parent);
            const contents = if (path_end == step.text.len) "" else step.text[path_end + 1 ..];
            const data = try std.mem.concat(player.arena, u8, &.{ contents, "\n" });
            try player.folder.writeFile(io, .{ .sub_path = path, .data = data });
        }

        /// The JSON of a step, on one line and with the story's root in it.
        fn message(player: *Self, step: *const Step) ![]const u8 {
            const arena = player.arena;
            const rooted = try std.mem.replaceOwned(u8, arena, step.text, root_name, player.root);
            const json = try player.with_text(rooted);
            const options: std.json.ParseOptions = .{ .parse_numbers = false };
            const value = std.json.parseFromSliceLeaky(std.json.Value, arena, json, options) catch {
                return player.fail(step.line, "no JSON: {s}", .{json});
            };
            const line = try std.json.Stringify.valueAlloc(arena, value, .{});
            if (line.len <= 2 or line[0] != '{') {
                return player.fail(step.line, "no message: {s}", .{json});
            }
            return line;
        }

        /// `json` with the contents of a file for the string that asks for them, if one does.
        fn with_text(player: *Self, json: []const u8) ![]const u8 {
            const start = std.mem.indexOf(u8, json, text_name) orelse return json;
            const path_start = start + text_name.len;
            const path_end = std.mem.indexOfScalarPos(u8, json, path_start, '"') orelse return json;
            const io = player.session.io;
            var folder = player.folder;
            if (player.sample) |path| folder = try std.Io.Dir.cwd().openDir(io, path, .{});
            defer if (player.sample != null) folder.close(io);
            const path = json[path_start..path_end];
            const text = try folder.readFileAlloc(io, path, player.arena, .limited(text_bytes_max));
            const string = try std.json.Stringify.valueAlloc(player.arena, text, .{});
            const parts = [_][]const u8{ json[0..start], string, json[path_end + 1 ..] };
            return std.mem.concat(player.arena, u8, &parts);
        }

        /// Sends the editor's message, and takes what the server answers.
        fn send(player: *Self, json: []const u8) !void {
            const out = &player.session.out;
            out.clearRetainingCapacity();
            const fields = json[1..];
            const parts = [_][]const u8{ "{", version_field, fields };
            try player.session.receive(try std.mem.concat(player.arena, u8, &parts));
            try player.take_sent();
        }

        /// Takes what the server sent since it was last cleared.
        fn take_sent(player: *Self) !void {
            var reader: std.Io.Reader = .fixed(player.session.out.written());
            // Each turn takes a message at least.
            while (reader.bufferedLen() > 0) {
                const sent = try lsp.readJsonMessage(&reader, player.arena);
                assert(std.mem.startsWith(u8, sent[1..], version_field));
                const sent_fields = sent[1 + version_field.len ..];
                // What only a server without time says of itself is in no transcript.
                const arena = player.arena;
                const known = try std.mem.replaceOwned(u8, arena, sent_fields, quiet_wish, "");
                const rest = try std.mem.concat(arena, u8, &.{ "{", known });
                try player.received.messages.append(arena, rest);
            }
        }

        /// Checks what the server did without a message.
        fn expect_state(player: *Self, step: *const Step) !void {
            // Another program doesn't show it.
            const server = player.session.server_here() orelse return;
            var actual: std.ArrayList(u8) = .empty;
            switch (step.kind) {
                .links => {
                    const count = server.links_count - player.links_count;
                    player.links_count = server.links_count;
                    try actual.print(player.arena, "{d}", .{count});
                },
                .open => for (0..server.stories.stories.len) |index| {
                    if (!server.stories.is_open[index]) continue;
                    const place = server.stories.stories[index].place;
                    if (actual.items.len > 0) try actual.append(player.arena, ' ');
                    const script = place.script orelse "";
                    try actual.print(player.arena, "{s}{s}", .{ place.root, script });
                },
                else => unreachable,
            }
            const root = player.root["file://".len..];
            const expected = try std.mem.replaceOwned(u8, player.arena, step.text, root_name, root);
            if (std.mem.eql(u8, expected, actual.items)) return;
            return player.fail(step.line, "expected\n  {s}\nbut found\n  {s}", .{
                expected, actual.items,
            });
        }

        /// Takes as many messages as `steps` starts with steps of any order: the same ones.
        fn expect_any_order(player: *Self, steps: []const Step) !u32 {
            var count: u32 = 0;
            for (steps) |step| {
                if (step.kind != .expected_any_order) break;
                count += 1;
            }
            const waiting = player.received.waiting();
            const sent = waiting[0..@min(count, waiting.len)];
            for (steps[0..count], 0..) |step, taken| {
                const expected = try player.message(&step);
                // Those found before are at the start, so that each stands for one step.
                for (sent[@min(taken, sent.len)..]) |*candidate| {
                    if (!std.mem.eql(u8, expected, candidate.*)) continue;
                    std.mem.swap([]const u8, candidate, &sent[taken]);
                    break;
                } else {
                    const others = waiting[@min(taken, waiting.len)..];
                    return player.fail(step.line, "expected\n  {s}\namong\n  {s}", .{
                        expected, try std.mem.join(player.arena, "\n  ", others),
                    });
                }
            }
            player.received.index += count;
            return count;
        }

        /// Checks that the steps took all the server sent.
        fn expect_silence(player: *Self, line: u32) !void {
            if (player.received.next()) |sent| {
                return player.fail(line, "before this the server also sent\n  {s}", .{sent});
            }
        }

        fn fail(
            player: *Self,
            line: u32,
            comptime format: []const u8,
            arguments: anytype,
        ) (Writer.Error || Error) {
            assert(line > 0);
            player.report.print("{s}:{d}: ", .{ player.name, line }) catch |failure| return failure;
            player.report.print(format ++ "\n", arguments) catch |failure| return failure;
            return error.TranscriptFailed;
        }
    };
}
