//! The server's life and its open files (server.zig), over messages in memory.

const std = @import("std");
const testing = std.testing;
const core = @import("core");
const limits = @import("limits.zig");
const Session = @import("test_session.zig").Session;

const initialized_utf16 =
    \\{"jsonrpc":"2.0","id":1,"result":{"capabilities":{"positionEncoding":"utf-16",
++
    \\"textDocumentSync":{"openClose":true,"change":1},
++
    \\"completionProvider":{"triggerCharacters":[".",":","=","@","(","#","\""," ","{"],
++
    \\"resolveProvider":true},"hoverProvider":true,
++
    \\"definitionProvider":true,"referencesProvider":true,
++
    \\"documentSymbolProvider":true,"workspaceSymbolProvider":true,
++
    \\"documentFormattingProvider":true,"renameProvider":true},"serverInfo":{"name":"kreate"}}}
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
    try session.receive(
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
    try session.receive(
        \\{"jsonrpc":"2.0","id":1,"method":"shutdown"}
    );
    try session.expect_refusal("1", -32002, "'initialize' comes first");
    try session.start();
    try session.receive(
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
    try session.receive(
        \\{"jsonrpc":"2.0","id":4,"method":"shutdown"}
    );
    try session.expect_refusal("4", -32600, "only 'exit' follows 'shutdown'");
}

test "an exit without a shutdown is an early one, at any time" {
    var session: Session = undefined;
    try session.init();
    defer session.deinit();
    try session.receive("{\"jsonrpc\":\"2.0\",\"method\":\"exit\"}");
    try testing.expectEqual(.exited_early, session.server.phase);
}

test "what can't be read is refused, and the server goes on" {
    var session: Session = undefined;
    try session.init();
    defer session.deinit();
    try session.start();
    try session.receive("{\"jsonrpc\"");
    try session.expect_refusal("null", -32700, "UnexpectedEndOfInput");
    try session.receive(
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
    const file_bytes_max = core.limits.file_bytes_max;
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

/// Files that take more than a session's memory for a story.
const long_files_count = 14;

fn write_long_files(folder: std.Io.Dir, text: []const u8) !void {
    var name_buffer: [16]u8 = undefined;
    for (0..long_files_count) |index| {
        const name = try std.fmt.bufPrint(&name_buffer, "z{d}.krt", .{index});
        try folder.writeFile(testing.io, .{ .sub_path = name, .data = text });
    }
}

test "a story that needs more memory says so once, and keeps its syntax errors" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    const long = try arena.alloc(u8, core.limits.file_bytes_max);
    @memset(long, '/');
    try write_long_files(folder.dir, long);
    var session: Session = undefined;
    try session.init();
    defer session.deinit();
    try session.start();
    const root = try folder.dir.realPathFileAlloc(testing.io, ".", arena);
    const opening = "{{\"jsonrpc\":\"2.0\",\"method\":\"textDocument/didOpen\",\"params\":" ++
        "{{\"textDocument\":{{\"uri\":\"file://{s}/story.krt\",\"languageId\":\"kreate\"," ++
        "\"version\":1,\"text\":\"var a = 1\\n\"}}}}}}";
    try session.receive(try std.fmt.allocPrint(arena, opening, .{root}));
    try session.wait(200);
    const said = &session.out.writer;
    try testing.expectEqual(1, std.mem.count(u8, said.buffered(), "window/showMessage"));
    const needs = " isn't linked: it needs 17 MiB or more, and the language server has 16 for it";
    try testing.expectEqual(1, std.mem.count(u8, said.buffered(), needs));
    const story = &session.server.stories.stories[0];
    try testing.expectEqual(null, story.linked);
    session.out.clearRetainingCapacity();
    const change = "{{\"jsonrpc\":\"2.0\",\"method\":\"textDocument/didChange\",\"params\":" ++
        "{{\"textDocument\":{{\"uri\":\"file://{s}/story.krt\",\"version\":{d}}}," ++
        "\"contentChanges\":[{{\"text\":\"{s}\\n\"}}]}}}}";
    try session.receive(try std.fmt.allocPrint(arena, change, .{ root, 2, "var = 1" }));
    try session.wait(200);
    try testing.expectEqual(1, std.mem.count(u8, said.buffered(), "\"severity\":1"));
    try session.receive(try std.fmt.allocPrint(arena, change, .{ root, 3, "var a = 2" }));
    // Once the files are shorter there is room, until they are long again.
    try write_long_files(folder.dir, "// Short.\n");
    try session.wait(2 * limits.rescan_ms);
    try testing.expect(story.linked != null);
    try testing.expectEqual(1 + long_files_count, story.linked.?.entries.len);
    try write_long_files(folder.dir, long);
    try session.wait(2 * limits.rescan_ms);
    try testing.expectEqual(null, story.linked);
    try testing.expectEqual(0, std.mem.count(u8, said.buffered(), "window/showMessage"));
}

test "a client that never says that it is quiet has its story linked at a request" {
    var memory: std.heap.ArenaAllocator = .init(testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    try folder.dir.writeFile(testing.io, .{ .sub_path = "story.krt", .data = "var a = 1\n" });
    try folder.dir.writeFile(testing.io, .{ .sub_path = "b.krt", .data = "var b = 1\n" });
    const root = try folder.dir.realPathFileAlloc(testing.io, ".", arena);
    var session: Session = undefined;
    try session.init_on(.editor);
    defer session.deinit();
    try session.start();
    const server = &session.server;
    try session.receive(try std.fmt.allocPrint(arena, "{{\"jsonrpc\":\"2.0\"," ++
        "\"method\":\"textDocument/didOpen\",\"params\":{{\"textDocument\":{{" ++
        "\"uri\":\"file://{s}/story.krt\",\"languageId\":\"kreate\",\"version\":1," ++
        "\"text\":\"var a = 1\\n\"}}}}}}", .{root}));
    try testing.expectEqual(0, server.links_count);
    const ask = try std.fmt.allocPrint(arena, "{{\"jsonrpc\":\"2.0\",\"id\":1," ++
        "\"method\":\"textDocument/hover\",\"params\":{{\"textDocument\":{{" ++
        "\"uri\":\"file://{s}/story.krt\"}}," ++
        "\"position\":{{\"line\":0,\"character\":4}}}}}}", .{root});
    // Each request looks at the disk, as nobody says what changes there.
    const texts = [_][]const u8{ "var b = 1\n", "var b = 1\n", "var b = 22\n" };
    for (texts, [_]u32{ 1, 1, 2 }) |b, links| {
        try folder.dir.writeFile(testing.io, .{ .sub_path = "b.krt", .data = b });
        try session.receive(ask);
        try testing.expectEqual(links, server.links_count);
    }
    // One that says so at least once is waited for.
    try folder.dir.writeFile(testing.io, .{ .sub_path = "b.krt", .data = "var b = 333\n" });
    try session.wait(limits.quiet_ms);
    try testing.expectEqual(3, server.links_count);
    try folder.dir.writeFile(testing.io, .{ .sub_path = "b.krt", .data = "var b = 4\n" });
    try session.receive(ask);
    try testing.expectEqual(3, server.links_count);
}
