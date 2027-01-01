//! The messages between the clerk and the server (spec §11.5), of which the clerk plays the
//! editor's side: what it sends, and what it reads of an answer. An answer goes to fizzy's
//! thread as bytes of its own (`pack_items`, `pack_location`).

const std = @import("std");
const builtin = @import("builtin");
const assert = std.debug.assert;
const lsp_server = @import("lsp_server");
const boundary = @import("../boundary.zig");

const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;
const Value = std.json.Value;
const uri_bytes_max = lsp_server.limits.uri_bytes_max;

pub const Position = struct { line: u32, character: u32 };

/// The position of byte `offset` of `text`, in UTF-8 as the server is asked to count in.
pub fn position_of(text: []const u8, offset: u32) Position {
    assert(offset <= text.len);
    const before = text[0..offset];
    const line: u32 = @intCast(std.mem.countScalar(u8, before, '\n'));
    const line_start = if (std.mem.lastIndexOfScalar(u8, before, '\n')) |end| end + 1 else 0;
    return .{ .line = line, .character = @intCast(offset - line_start) };
}

/// The byte that `position` is at, or null for a place that `text` hasn't.
pub fn offset_of(text: []const u8, position: Position) ?u32 {
    var start: usize = 0;
    for (0..position.line) |_| {
        start = (std.mem.indexOfScalarPos(u8, text, start, '\n') orelse return null) + 1;
    }
    const line_end = std.mem.indexOfScalarPos(u8, text, start, '\n') orelse text.len;
    if (position.character > line_end - start) return null;
    return @intCast(start + position.character);
}

/// Writes the URI of the file at the absolute `path`. The system's own separator becomes `/`.
pub fn write_uri(writer: *Writer, path: []const u8) Writer.Error!void {
    assert(path.len > 0);
    var buffer: [uri_bytes_max]u8 = undefined;
    if (path.len > buffer.len) return error.WriteFailed;
    const slashed = buffer[0..path.len];
    @memcpy(slashed, path);
    if (builtin.os.tag == .windows) std.mem.replaceScalar(u8, slashed, '\\', '/');
    const name_start = (std.mem.lastIndexOfScalar(u8, slashed, '/') orelse
        return error.WriteFailed) + 1;
    if (name_start == slashed.len) return error.WriteFailed;
    // The root folder keeps its slash.
    const folder = slashed[0..@max(name_start - 1, 1)];
    try lsp_server.uri.write(writer, folder, slashed[name_start..]);
}

/// The path of a URI as fizzy writes one, in `buffer`.
pub fn path_of(uri: []const u8, buffer: []u8) ?[]const u8 {
    if (uri.len > buffer.len) return null;
    const path = lsp_server.uri.path_of(uri, buffer) orelse return null;
    if (builtin.os.tag == .windows) {
        const start = @intFromPtr(path.ptr) - @intFromPtr(buffer.ptr);
        std.mem.replaceScalar(u8, buffer[start..][0..path.len], '/', '\\');
    }
    return path;
}

fn write_json(writer: *Writer, value: anytype) Writer.Error!void {
    try std.json.Stringify.value(value, .{}, writer);
}

const plain = [_][]const u8{"plaintext"};
const markdown = [_][]const u8{ "markdown", "plaintext" };

/// What fizzy shows: Markdown, which a plugin that comes with it draws.
const capabilities = .{
    .general = .{ .positionEncodings = [_][]const u8{"utf-8"} },
    .textDocument = .{
        .hover = .{ .contentFormat = markdown },
        .completion = .{ .completionItem = .{ .documentationFormat = markdown } },
        .codeAction = .{
            .codeActionLiteralSupport = .{
                .codeActionKind = .{ .valueSet = [_][]const u8{"quickfix"} },
            },
        },
    },
};

pub fn write_initialize(writer: *Writer, id: u32) Writer.Error!void {
    try write_json(writer, .{
        .jsonrpc = "2.0",
        .id = id,
        .method = "initialize",
        .params = .{ .capabilities = capabilities },
    });
}

pub fn write_initialized(writer: *Writer) Writer.Error!void {
    try write_json(writer, .{ .jsonrpc = "2.0", .method = "initialized", .params = struct {}{} });
}

pub fn write_open(
    writer: *Writer,
    uri: []const u8,
    version: i32,
    text: []const u8,
) Writer.Error!void {
    try write_json(writer, .{
        .jsonrpc = "2.0",
        .method = "textDocument/didOpen",
        .params = .{
            .textDocument = .{
                .uri = uri,
                // The server goes by the file's name.
                .languageId = "",
                .version = version,
                .text = text,
            },
        },
    });
}

pub fn write_change(
    writer: *Writer,
    uri: []const u8,
    version: i32,
    text: []const u8,
) Writer.Error!void {
    try write_json(writer, .{
        .jsonrpc = "2.0",
        .method = "textDocument/didChange",
        .params = .{
            .textDocument = .{ .uri = uri, .version = version },
            .contentChanges = .{.{ .text = text }},
        },
    });
}

pub fn write_close(writer: *Writer, uri: []const u8) Writer.Error!void {
    try write_json(writer, .{
        .jsonrpc = "2.0",
        .method = "textDocument/didClose",
        .params = .{ .textDocument = .{ .uri = uri } },
    });
}

/// A file that changed on the disk: how doesn't matter to the server.
pub const Change = struct { uri: []const u8, type: u32 = 2 };

pub fn write_changes(writer: *Writer, changes: []const Change) Writer.Error!void {
    try write_json(writer, .{
        .jsonrpc = "2.0",
        .method = "workspace/didChangeWatchedFiles",
        .params = .{ .changes = changes },
    });
}

pub fn write_question(
    writer: *Writer,
    id: u32,
    method: []const u8,
    uri: []const u8,
    position: Position,
) Writer.Error!void {
    try write_json(writer, .{
        .jsonrpc = "2.0",
        .id = id,
        .method = method,
        .params = .{ .textDocument = .{ .uri = uri }, .position = position },
    });
}

/// Asks for a completion as an editor does once `trigger` was typed, or a letter for null.
pub fn write_completion(
    writer: *Writer,
    id: u32,
    uri: []const u8,
    position: Position,
    trigger: ?[]const u8,
) Writer.Error!void {
    const Context = struct { triggerKind: u32, triggerCharacter: ?[]const u8 };
    const context: Context = .{
        .triggerKind = if (trigger == null) 1 else 2,
        .triggerCharacter = trigger,
    };
    try std.json.Stringify.value(.{
        .jsonrpc = "2.0",
        .id = id,
        .method = "textDocument/completion",
        .params = .{
            .textDocument = .{ .uri = uri },
            .position = position,
            .context = context,
        },
    }, .{ .emit_null_optional_fields = false }, writer);
}

pub fn write_formatting(writer: *Writer, id: u32, uri: []const u8) Writer.Error!void {
    try write_json(writer, .{
        .jsonrpc = "2.0",
        .id = id,
        .method = "textDocument/formatting",
        .params = .{
            .textDocument = .{ .uri = uri },
            // The layout is kreate's, whatever an editor's settings are.
            .options = .{ .tabSize = 2, .insertSpaces = true },
        },
    });
}

pub fn write_outline(writer: *Writer, id: u32, uri: []const u8) Writer.Error!void {
    try write_json(writer, .{
        .jsonrpc = "2.0",
        .id = id,
        .method = "textDocument/documentSymbol",
        .params = .{ .textDocument = .{ .uri = uri } },
    });
}

pub fn write_references(
    writer: *Writer,
    id: u32,
    uri: []const u8,
    position: Position,
) Writer.Error!void {
    try write_json(writer, .{
        .jsonrpc = "2.0",
        .id = id,
        .method = "textDocument/references",
        .params = .{
            .textDocument = .{ .uri = uri },
            .position = position,
            .context = .{ .includeDeclaration = true },
        },
    });
}

pub fn write_rename(
    writer: *Writer,
    id: u32,
    uri: []const u8,
    position: Position,
    name: []const u8,
) Writer.Error!void {
    try write_json(writer, .{
        .jsonrpc = "2.0",
        .id = id,
        .method = "textDocument/rename",
        .params = .{
            .textDocument = .{ .uri = uri },
            .position = position,
            .newName = name,
        },
    });
}

/// Asks for the fixes of what is wrong in `range`.
pub fn write_fixes(writer: *Writer, id: u32, uri: []const u8, range: Range) Writer.Error!void {
    try write_json(writer, .{
        .jsonrpc = "2.0",
        .id = id,
        .method = "textDocument/codeAction",
        .params = .{
            .textDocument = .{ .uri = uri },
            .range = range,
            .context = .{
                .diagnostics = [_]u32{},
                .only = [_][]const u8{"quickfix"},
            },
        },
    });
}

pub fn write_search(writer: *Writer, id: u32, words: []const u8) Writer.Error!void {
    try write_json(writer, .{
        .jsonrpc = "2.0",
        .id = id,
        .method = "workspace/symbol",
        .params = .{ .query = words },
    });
}

/// Asks what an item means, by its label and the numbers it came with.
pub fn write_resolve(writer: *Writer, id: u32, item: *const Item) Writer.Error!void {
    try write_json(writer, .{
        .jsonrpc = "2.0",
        .id = id,
        .method = "completionItem/resolve",
        .params = .{ .label = item.label, .data = item.data },
    });
}

/// What a message is, before its result is read.
pub const Head = struct {
    id: ?u32 = null,
    method: ?[]const u8 = null,
    result: ?Value = null,
    params: ?Value = null,
    /// Why a request was refused.
    @"error": ?struct { message: []const u8 } = null,
};

const parse_options: std.json.ParseOptions = .{ .ignore_unknown_fields = true };

pub fn read_head(arena: Allocator, json: []const u8) ?Head {
    return std.json.parseFromSliceLeaky(Head, arena, json, parse_options) catch null;
}

pub fn read(comptime Type: type, arena: Allocator, value: Value) ?Type {
    return std.json.parseFromValueLeaky(Type, arena, value, parse_options) catch null;
}

/// The text of a `window/showMessage`.
pub fn read_message(arena: Allocator, params: Value) ?[]const u8 {
    const shown = read(struct { message: []const u8 }, arena, params) orelse return null;
    return shown.message;
}

const Markup = struct { value: []const u8 };
pub const Range = struct { start: Position, end: Position };

pub fn read_hover(arena: Allocator, result: Value) ?[]const u8 {
    const hover = read(struct { contents: Markup }, arena, result) orelse return null;
    return hover.contents.value;
}

/// What is wrong with a file, or worth knowing.
pub const Diagnostic = struct {
    range: Range,
    /// 1 for an error.
    severity: u32 = 1,
    code: []const u8 = "",
    message: []const u8,
};

/// What `textDocument/publishDiagnostics` says.
pub const Published = struct { uri: []const u8, diagnostics: []const Diagnostic };

pub const Symbol = struct {
    name: []const u8,
    kind: u32,
    selectionRange: Range,
    children: ?[]const Symbol = null,
};

/// What a search among the declarations finds.
pub const Declared = struct { name: []const u8, kind: u32, location: Location };

/// How a list shows what is declared, by the protocol's number for it (outlines.zig of the
/// server's).
pub fn row_kind_of(number: u32) boundary.RowKind {
    return switch (number) {
        5 => .area,
        24 => .cue,
        6, 12 => .function,
        13 => .variable,
        10 => .type,
        22 => .value,
        14 => .constant,
        else => .field,
    };
}

pub const TextEdit = struct { range: Range, newText: []const u8 };

/// The new texts of a change, each file's by its URI.
pub const Changes = std.json.ArrayHashMap([]const TextEdit);
pub const WorkspaceEdit = struct { changes: Changes };

pub const Action = struct {
    title: []const u8,
    diagnostics: []const Diagnostic = &.{},
    edit: ?WorkspaceEdit = null,
};

pub const Location = struct { uri: []const u8, range: Range };

pub fn read_location(arena: Allocator, result: Value) ?Location {
    return read(Location, arena, result);
}

/// The text that formatting gives, which the server sends as one edit of the whole file.
pub fn read_layout(arena: Allocator, result: Value) ?[]const u8 {
    const Edit = struct { range: Range, newText: []const u8 };
    const edits = read([]const Edit, arena, result) orelse return null;
    if (edits.len != 1) return null;
    const start = edits[0].range.start;
    if (start.line != 0 or start.character != 0) return null;
    return edits[0].newText;
}

/// An item of a completion as the server sends it.
pub const Item = struct {
    label: []const u8,
    kind: u32 = 1,
    detail: []const u8 = "",
    documentation: ?Markup = null,
    textEdit: struct { range: Range, newText: []const u8 },
    data: ?Value = null,

    fn kind_of(item: *const Item) boundary.ItemKind {
        // The protocol's numbers.
        return switch (item.kind) {
            2, 3, 4 => .function,
            5, 10 => .field,
            6 => .variable,
            7, 8, 13, 22, 25 => .type,
            9, 17, 19 => .folder,
            12, 20, 21 => .value,
            14 => .keyword,
            else => .other,
        };
    }
};

pub fn read_items(arena: Allocator, result: Value) ?[]Item {
    const list = read(struct { items: []Item }, arena, result) orelse return null;
    return list.items;
}

pub fn read_documentation(arena: Allocator, result: Value) ?[]const u8 {
    const Resolved = struct { documentation: ?Markup = null };
    const resolved = read(Resolved, arena, result) orelse return null;
    return (resolved.documentation orelse return null).value;
}

/// An answer's text, somewhere after its records.
const Span = extern struct { start: u32, len: u32 };

const PackedItem = extern struct {
    label: Span,
    text: Span,
    detail: Span,
    documentation: Span,
    start: u32,
    end: u32,
    kind: boundary.ItemKind,
};

/// Puts bytes one after the other.
const Packer = struct {
    bytes: []u8,
    used: u32,

    fn add(packer: *Packer, text: []const u8) error{NoRoom}!Span {
        assert(packer.used <= packer.bytes.len);
        if (text.len > packer.bytes.len - packer.used) return error.NoRoom;
        const span: Span = .{ .start = packer.used, .len = @intCast(text.len) };
        @memcpy(packer.bytes[span.start..][0..span.len], text);
        packer.used += span.len;
        return span;
    }
};

/// `items` for the text they complete, in `bytes`: as many as there is room for.
pub fn pack_items(items: []const Item, text: []const u8, bytes: []align(8) u8) []const u8 {
    assert(items.len <= boundary.items_max);
    const records_bytes = boundary.items_max * @sizeOf(PackedItem);
    assert(bytes.len > 8 + records_bytes);
    const records: *[boundary.items_max]PackedItem = @ptrCast(bytes[8..][0..records_bytes]);
    var packer: Packer = .{ .bytes = bytes, .used = 8 + records_bytes };
    var count: u32 = 0;
    for (items) |*item| {
        const range = item.textEdit.range;
        const start = offset_of(text, range.start) orelse continue;
        const end = offset_of(text, range.end) orelse continue;
        if (start > end) continue;
        const documentation = if (item.documentation) |markup| markup.value else "";
        const label = packer.add(item.label) catch break;
        const is_label = std.mem.eql(u8, item.label, item.textEdit.newText);
        records[count] = .{
            .label = label,
            .text = if (is_label) label else packer.add(item.textEdit.newText) catch break,
            .detail = packer.add(item.detail) catch break,
            .documentation = packer.add(documentation) catch break,
            .start = start,
            .end = end,
            .kind = item.kind_of(),
        };
        count += 1;
    }
    @as(*u32, @ptrCast(bytes[0..4])).* = count;
    return bytes[0..packer.used];
}

/// The items in the bytes of `pack_items`, whose texts stay there.
pub fn unpack_items(
    bytes: []align(8) const u8,
    items: *[boundary.items_max]boundary.Item,
) []const boundary.Item {
    const count = @as(*const u32, @ptrCast(bytes[0..4])).*;
    assert(count <= items.len);
    const records_bytes = boundary.items_max * @sizeOf(PackedItem);
    const records: *const [boundary.items_max]PackedItem =
        @ptrCast(bytes[8..][0..records_bytes]);
    for (items[0..count], records[0..count]) |*item, *record| {
        item.* = .{
            .label = text_at(bytes, record.label),
            .text = text_at(bytes, record.text),
            .detail = text_at(bytes, record.detail),
            .documentation = text_at(bytes, record.documentation),
            .start = record.start,
            .end = record.end,
            .kind = record.kind,
        };
    }
    return items[0..count];
}

fn text_at(bytes: []const u8, span: Span) boundary.Bytes {
    return .of(bytes[span.start..][0..span.len]);
}

pub fn pack_location(location: *const Location, bytes: []align(8) u8) ?[]const u8 {
    const head: *[2]u32 = @ptrCast(bytes[0..8]);
    head.* = .{ location.range.start.line, location.range.start.character };
    const path = path_of(location.uri, bytes[8..]) orelse return null;
    // On Windows a URI has a `/` before the drive.
    @memmove(bytes[8..][0..path.len], path);
    return bytes[0 .. 8 + path.len];
}

pub fn unpack_location(bytes: []align(8) const u8) boundary.Location {
    const head: *const [2]u32 = @ptrCast(bytes[0..8]);
    return .{ .path = .of(bytes[8..]), .line = head[0], .column = head[1] };
}

const testing = std.testing;

test "a byte's position gives the byte again" {
    const text = "Fähre\nab\n\nc";
    for ([_]struct { u32, Position }{
        .{ 0, .{ .line = 0, .character = 0 } },
        .{ 6, .{ .line = 0, .character = 6 } },
        .{ 7, .{ .line = 1, .character = 0 } },
        .{ 10, .{ .line = 2, .character = 0 } },
        .{ 12, .{ .line = 3, .character = 1 } },
    }) |case| {
        const offset, const position = case;
        try testing.expectEqual(position, position_of(text, offset));
        try testing.expectEqual(offset, offset_of(text, position));
    }
    try testing.expectEqual(null, offset_of(text, .{ .line = 1, .character = 3 }));
    try testing.expectEqual(null, offset_of(text, .{ .line = 4, .character = 0 }));
}

test "a path's URI gives the path again" {
    const path = if (builtin.os.tag == .windows) "C:\\a b\\ü.krt" else "/a b/ü.krt";
    const folder_of_root = if (builtin.os.tag == .windows) "C:\\x.krt" else "/x.krt";
    for ([_][]const u8{ path, folder_of_root }) |expected| {
        var uri_buffer: [128]u8 = undefined;
        var writer: Writer = .fixed(&uri_buffer);
        try write_uri(&writer, expected);
        var buffer: [128]u8 = undefined;
        try testing.expectEqualStrings(expected, path_of(writer.buffered(), &buffer).?);
    }
    var writer: Writer = .failing;
    try testing.expectError(error.WriteFailed, write_uri(&writer, "untitled"));
}

test "items go through bytes" {
    var bytes: [8192]u8 align(8) = undefined;
    const text = "-> har\n";
    const range: Range = .{
        .start = .{ .line = 0, .character = 3 },
        .end = .{ .line = 0, .character = 6 },
    };
    const outside: Range = .{ .start = range.start, .end = .{ .line = 0, .character = 7 } };
    const packed_bytes = pack_items(&.{
        .{
            .label = "harbour",
            .kind = 19,
            .documentation = .{ .value = "**the harbour**" },
            .textEdit = .{ .range = range, .newText = "harbour" },
        },
        .{ .label = "no", .textEdit = .{ .range = outside, .newText = "no" } },
        .{ .label = "Greeting", .textEdit = .{ .range = range, .newText = "| Hi.\n| Ho." } },
    }, text, &bytes);
    var items: [boundary.items_max]boundary.Item = undefined;
    const found = unpack_items(@alignCast(packed_bytes), &items);
    try testing.expectEqual(2, found.len);
    try testing.expectEqualStrings("harbour", found[0].label.slice());
    try testing.expectEqualStrings("harbour", found[0].text.slice());
    try testing.expectEqualStrings("**the harbour**", found[0].documentation.slice());
    try testing.expectEqual(boundary.ItemKind.folder, found[0].kind);
    try testing.expectEqualStrings("har", text[found[0].start..found[0].end]);
    try testing.expectEqualStrings("Greeting", found[1].label.slice());
    try testing.expectEqualStrings("| Hi.\n| Ho.", found[1].text.slice());
}
