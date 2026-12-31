//! Plays every transcript of test/lsp, and checks the player (transcript.zig).

const std = @import("std");
const testing = std.testing;
const Session = @import("test_session.zig").Session;
const transcript = @import("transcript.zig");

const transcripts_folder = "test/lsp";
const transcript_bytes_max = 1024 * 1024;

/// Plays `text` to a new server; what the player says of it goes to `report`.
fn play(name: []const u8, text: []const u8, report: *std.Io.Writer, kind: Session.Kind) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    var session: Session = undefined;
    try session.init_on(kind);
    defer session.deinit();
    try transcript.play(&session, arena.allocator(), name, text, folder.dir, report);
}

test "every transcript plays" {
    try play_all(.process);
}

test "every transcript plays on a host that only says when it is quiet" {
    try play_all(.editor);
}

fn play_all(kind: Session.Kind) !void {
    const io = testing.io;
    var folder = try std.Io.Dir.cwd().openDir(io, transcripts_folder, .{ .iterate = true });
    defer folder.close(io);
    var files = folder.iterate();
    var count: u32 = 0;
    var failed_count: u32 = 0;
    while (try files.next(io)) |file| {
        if (!std.mem.endsWith(u8, file.name, ".lsptest")) continue;
        count += 1;
        const text = try folder.readFileAlloc(
            io,
            file.name,
            testing.allocator,
            .limited(transcript_bytes_max),
        );
        defer testing.allocator.free(text);
        var report: std.Io.Writer.Allocating = .init(testing.allocator);
        defer report.deinit();
        play(file.name, text, &report.writer, kind) catch |failure| {
            std.debug.print("{t}: {s}", .{ failure, report.written() });
            failed_count += 1;
        };
    }
    try testing.expect(count > 0);
    try testing.expectEqual(0, failed_count);
}

const start =
    \\> {"id":1,"method":"initialize","params":{"capabilities":{}}}
    \\< {"id":1,"result":{"capabilities":{"positionEncoding":"utf-16",
    \\  "textDocumentSync":{"openClose":true,"change":1},
    \\  "completionProvider":{"triggerCharacters":[".",":","=","@","(","#","\""," ","{"],
    \\  "resolveProvider":true},"hoverProvider":true,"definitionProvider":true,
    \\  "referencesProvider":true,"documentSymbolProvider":true,
    \\  "workspaceSymbolProvider":true,"documentFormattingProvider":true,"renameProvider":true},
    \\  "serverInfo":{"name":"kreate"}}}
    \\
;

test "a wrong expectation fails, with what was expected and what came" {
    const cases = [_]struct { []const u8, []const u8 }{
        .{
            start ++
                \\> {"id":2,"method":"shutdown"}
                \\< {"id":3,"result":null}
            ,
            \\t:10: expected
            \\  {"id":3,"result":null}
            \\but the server sent
            \\  {"id":2,"result":null}
            \\
        },
        .{
            start ++
                \\> {"id":2,"method":"shutdown"}
                \\> {"method":"exit"}
            ,
            \\t:10: before this the server also sent
            \\  {"id":2,"result":null}
            \\
        },
        .{
            start ++
                \\> {"id":2,"method":"shutdown"}
            ,
            \\t:9: before this the server also sent
            \\  {"id":2,"result":null}
            \\
        },
        .{
            start ++
                \\> {"method":"initialized","params":{}}
                \\< {"id":"$root"}
            ,
            "t:10: the server sent nothing instead of\n  {\"id\":\"file:///",
        },
        .{
            start ++
                \\> {"id":2,"method":"shutdown"}
                \\<< {"id":2,"result":null}
                \\<< {"id":3,"result":null}
            ,
            "t:11: expected\n  {\"id\":3,\"result\":null}\namong\n  \n",
        },
    };
    for (cases) |case| try expect_failure(case[0], case[1]);
}

test "what is no transcript is refused, with its line" {
    const cases = [_]struct { []const u8, []const u8 }{
        .{ "\n# A comment\n  {}", "t:3: goes on with no line\n" },
        .{ "> {}\n| text", "t:2: '|' is for the lines of a file\n" },
        .{ "file a.krt\n  text", "t:2: '|' is for the lines of a file\n" },
        .{ ">{}", "t:1: no line of a transcript's: '>{}'\n" },
        .{ "> {", "t:1: no JSON: {\n" },
        .{ "> []", "t:1: no message: []\n" },
    };
    for (cases) |case| try expect_failure(case[0], case[1]);
}

/// Checks that the report of `text`, called "t", starts with `said`.
fn expect_failure(text: []const u8, said: []const u8) !void {
    var report: std.Io.Writer.Allocating = .init(testing.allocator);
    defer report.deinit();
    try testing.expectError(error.TranscriptFailed, play("t", text, &report.writer, .process));
    const written = report.written();
    try testing.expectEqualStrings(said, written[0..@min(said.len, written.len)]);
}
