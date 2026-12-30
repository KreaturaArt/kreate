//! The server's life and its open files (server.zig), over messages in memory.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const lsp = @import("lsp");
const Budget = @import("budget.zig").Budget;
const limits = @import("limits.zig");
const Server = @import("server.zig").Server;

const alignment = std.mem.Alignment.fromByteUnits(compiler.memory_carver.alignment_max);

/// A server with its memory, and what it wrote. Its memory comes from the system's pages
/// without being filled, as the command's does: most of it is never touched.
const Session = struct {
    shared: []align(compiler.memory_carver.alignment_max) u8,
    story: [8]u8 align(compiler.memory_carver.alignment_max) = undefined,
    out: std.Io.Writer.Allocating,
    log: std.Io.Writer.Allocating,
    server: Server,

    fn init(session: *Session) !void {
        const bytes: usize = @intCast(Budget.shared_bytes());
        const pages = std.heap.page_allocator;
        const memory = pages.rawAlloc(bytes, alignment, @returnAddress()) orelse
            return error.OutOfMemory;
        session.shared = @alignCast(memory[0..bytes]);
        session.out = .init(testing.allocator);
        session.log = .init(testing.allocator);
        const budget: Budget = .init(session.shared, @splat(&session.story));
        session.server = .init(&budget, &session.out.writer, &session.log.writer);
    }

    fn deinit(session: *Session) void {
        std.heap.page_allocator.rawFree(session.shared, alignment, @returnAddress());
        session.out.deinit();
        session.log.deinit();
    }

    /// Sends `json`, and checks what comes back: the messages' JSON, a line each.
    fn expect(session: *Session, json: []const u8, answers: []const u8) !void {
        session.out.clearRetainingCapacity();
        try session.server.receive(json);
        try session.expect_sent(answers);
    }

    fn expect_sent(session: *Session, answers: []const u8) !void {
        var reader: std.Io.Reader = .fixed(session.out.written());
        var lines: std.Io.Writer.Allocating = .init(testing.allocator);
        defer lines.deinit();
        while (reader.bufferedLen() > 0) {
            const message = try lsp.readJsonMessage(&reader, testing.allocator);
            defer testing.allocator.free(message);
            try lines.writer.print("{s}\n", .{message});
        }
        try testing.expectEqualStrings(answers, lines.written());
    }

    /// Checks that the server refused something, and why; `id` as in JSON.
    fn expect_refusal(session: *Session, id: []const u8, code: i32, text: []const u8) !void {
        var buffer: [256]u8 = undefined;
        const format = "{{\"jsonrpc\":\"2.0\",\"id\":{s},\"error\":" ++
            "{{\"code\":{d},\"message\":\"{s}\"}}}}\n";
        try session.expect_sent(try std.fmt.bufPrint(&buffer, format, .{ id, code, text }));
        session.out.clearRetainingCapacity();
    }

    fn expect_log(session: *Session, text: []const u8) !void {
        try testing.expectEqualStrings(text, session.log.written());
        session.log.clearRetainingCapacity();
    }

    fn start(session: *Session) !void {
        try session.server.receive(
            \\{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"capabilities":{}}}
        );
        try session.server.receive(
            \\{"jsonrpc":"2.0","method":"initialized","params":{}}
        );
        session.out.clearRetainingCapacity();
    }
};

const initialized_utf16 =
    \\{"jsonrpc":"2.0","id":1,"result":{"capabilities":{"positionEncoding":"utf-16",
++
    \\"textDocumentSync":{"openClose":true,"change":1}},"serverInfo":{"name":"kreate"}}}
++ "\n";

test "a session, from initialize to exit" {
    var session: Session = undefined;
    try session.init();
    defer session.deinit();
    try session.expect(
        \\{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"processId":null,
        \\"rootUri":null,"capabilities":{"general":{"positionEncodings":["utf-16"]}}}}
    , initialized_utf16);
    try session.expect(
        \\{"jsonrpc":"2.0","method":"initialized","params":{}}
    , "");
    try session.expect(
        \\{"jsonrpc":"2.0","id":"two","method":"shutdown"}
    ,
        \\{"jsonrpc":"2.0","id":"two","result":null}
        \\
    );
    try testing.expect(!session.server.has_exited());
    try session.expect(
        \\{"jsonrpc":"2.0","method":"exit"}
    , "");
    try testing.expectEqual(.exited, session.server.phase);
    try session.expect_log("");
}

test "columns count bytes for an editor that can" {
    var session: Session = undefined;
    try session.init();
    defer session.deinit();
    try session.server.receive(
        \\{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":
        \\{"general":{"positionEncodings":["utf-32","utf-16","utf-8"]}}}}
    );
    try testing.expectEqual(.@"utf-8", session.server.encoding);
    const said = session.out.written();
    try testing.expect(std.mem.indexOf(u8, said, "\"positionEncoding\":\"utf-8\"") != null);
}

test "requests out of their order are refused" {
    var session: Session = undefined;
    try session.init();
    defer session.deinit();
    try session.server.receive(
        \\{"jsonrpc":"2.0","id":1,"method":"shutdown"}
    );
    try session.expect_refusal("1", -32002, "'initialize' comes first");
    try session.start();
    try session.server.receive(
        \\{"jsonrpc":"2.0","id":2,"method":"initialize","params":{"capabilities":{}}}
    );
    try session.expect_refusal("2", -32600, "'initialize' comes once");
    try session.expect(
        \\{"jsonrpc":"2.0","id":3,"method":"shutdown"}
    ,
        \\{"jsonrpc":"2.0","id":3,"result":null}
        \\
    );
    session.out.clearRetainingCapacity();
    try session.server.receive(
        \\{"jsonrpc":"2.0","id":4,"method":"shutdown"}
    );
    try session.expect_refusal("4", -32600, "only 'exit' follows 'shutdown'");
}

test "an exit without a shutdown is an early one, at any time" {
    var session: Session = undefined;
    try session.init();
    defer session.deinit();
    try session.server.receive("{\"jsonrpc\":\"2.0\",\"method\":\"exit\"}");
    try testing.expectEqual(.exited_early, session.server.phase);
}

test "what can't be read is refused, and the server goes on" {
    var session: Session = undefined;
    try session.init();
    defer session.deinit();
    try session.start();
    try session.server.receive("{\"jsonrpc\"");
    try session.expect_refusal("null", -32700, "UnexpectedEndOfInput");
    try session.server.receive(
        \\{"jsonrpc":"2.0","id":5,"method":"workspace/nothing","params":{"deep":[[1]]}}
    );
    try session.expect_refusal("5", -32601, "the server has no such request");
    session.log.clearRetainingCapacity();
    // A notification is never answered, so one that can't be read is only logged.
    try session.expect(
        \\{"jsonrpc":"2.0","method":"textDocument/didClose","params":{"textDocument":7}}
    , "");
    try session.expect_log("kreate lsp: textDocument/didClose is passed over: UnexpectedToken\n");
    try session.expect(
        \\{"jsonrpc":"2.0","method":"$/cancelRequest","params":{"id":5}}
    , "");
    session.out.clearRetainingCapacity();
    try session.server.refuse_too_long(9_000_000);
    try session.expect_refusal("null", -32600, "a message of 9000000 bytes is too long");
    try session.server.refuse_headerless();
    try session.expect_refusal("null", -32700, "a message without a Content-Length header");
    try testing.expectEqual(.running, session.server.phase);
}

test "files open, change and close" {
    var session: Session = undefined;
    try session.init();
    defer session.deinit();
    try session.start();
    const uri = "file:///story/story.krt";
    const documents = &session.server.documents;
    try session.expect(
        \\{"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{
        \\"uri":"file:///story/story.krt","languageId":"kreate","version":1,
        \\"text":"var a = \"x\"\n"}}}
    , "");
    const slot = documents.find(uri).?;
    try testing.expectEqualStrings("var a = \"x\"\n", documents.text_of(slot).?);
    try session.expect(
        \\{"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{
        \\"uri":"file:///story/story.krt","version":2},"contentChanges":[{"text":"var"},
        \\{"text":"var a = 2\n"}]}}
    , "");
    try testing.expectEqualStrings("var a = 2\n", documents.text_of(slot).?);
    try testing.expectEqual(2, documents.documents[slot].version);
    try session.expect_log("");
    // Against what the server asked for: it keeps the text it has.
    try session.expect(
        \\{"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{
        \\"uri":"file:///story/story.krt","version":3},"contentChanges":[{"range":{
        \\"start":{"line":0,"character":0},"end":{"line":0,"character":3}},"text":"x"}]}}
    , "");
    try session.expect_log("kreate lsp: 'file:///story/story.krt' changed in part, " ++
        "but was to be sent whole\n");
    try testing.expectEqualStrings("var a = 2\n", documents.text_of(slot).?);
    try session.expect(
        \\{"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{
        \\"uri":"file:///main.zig","languageId":"zig","version":1,"text":""}}}
    , "");
    try session.expect_log("kreate lsp: 'file:///main.zig' is no file of a story's: 'zig'\n");
    try testing.expectEqual(1, documents.count());
    try session.expect(
        \\{"jsonrpc":"2.0","method":"textDocument/didClose","params":{"textDocument":{
        \\"uri":"file:///story/story.krt"}}}
    , "");
    try testing.expectEqual(0, documents.count());
}

test "every open file fits at its longest, and one too many is refused" {
    var session: Session = undefined;
    try session.init();
    defer session.deinit();
    const documents = &session.server.documents;
    const file_bytes_max = @import("core").limits.file_bytes_max;
    const longest = try testing.allocator.alloc(u8, file_bytes_max + 1);
    defer testing.allocator.free(longest);
    @memset(longest, 'x');
    var uri_buffer: [32]u8 = undefined;
    for (0..limits.documents_max) |index| {
        const uri = try std.fmt.bufPrint(&uri_buffer, "file:///{d}.krt", .{index});
        // Only some are long, as each one's copy takes a while.
        const text = if (index % 64 == 0) longest[0..file_bytes_max] else "short";
        _ = try documents.open(uri, .script, 1, text);
    }
    const one_more = documents.open("file:///more.krt", .script, 1, "");
    try testing.expectError(error.TooManyDocuments, one_more);
    try testing.expectEqual(file_bytes_max, documents.text_of(64).?.len);
    documents.change(64, 2, longest);
    try testing.expectEqual(null, documents.text_of(64));
    documents.change(64, 3, "short again");
    try testing.expectEqualStrings("short again", documents.text_of(64).?);
    documents.close(3);
    const uri: [limits.uri_bytes_max + 1]u8 = @splat('u');
    try testing.expectError(error.UriTooLong, documents.open(&uri, .script, 1, ""));
    try testing.expectEqual(3, try documents.open(uri[0..limits.uri_bytes_max], .schema, 1, "s"));
}
