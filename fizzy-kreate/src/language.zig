//! What fizzy's text editor asks of a file of a story's, answered by the service (service.zig):
//! hover, completion, definition and layout. fizzy asks for the first two in every frame, so
//! they give what is known by now; when there is more the service has fizzy draw again.
//!
//! fizzy says when a file opens, but not what its text becomes: each question brings the text,
//! and `document_changed` one that nobody asks about.

const std = @import("std");
const assert = std.debug.assert;
const sdk = @import("fizzy_sdk");
const boundary = @import("boundary.zig");
const editor = @import("editor.zig");
const outline = @import("outline.zig");
const search = @import("search.zig");
const travel = @import("travel.zig");

const calls = boundary.calls;
const Bytes = boundary.Bytes;
const Item = sdk.language.CompletionItem;

const id = "kreate";
/// The files the language server serves (spec §11.5.3).
const extensions = [_][]const u8{ ".krt", ".kreate", ".ziggy", ".ziggy-schema" };

/// Whether the service runs. It starts with the first file that is one of `extensions`, so that
/// it costs nothing where there is no story.
const Service = enum { off, running, failed };
var service: Service = .off;

const service_host: boundary.Host = .{ .wake = wake, .log = log, .panic = panic };

fn wake() callconv(.c) void {
    sdk.refresh();
}

fn log(line: Bytes) callconv(.c) void {
    sdk.host().logLine(.info, id, line.slice());
}

fn panic(message: Bytes, address: u64) callconv(.c) noreturn {
    sdk.dylib.panic.call(message.slice(), @intCast(address));
}

fn is_served(extension: []const u8) bool {
    for (extensions) |served| {
        if (std.ascii.eqlIgnoreCase(extension, served)) return true;
    }
    return false;
}

/// What a list says before that.
pub const nothing_open = "Open one of a story's files.";

pub fn is_running() bool {
    return service == .running;
}

/// Whether the file at `path` is one that the language server serves.
pub fn serves(path: []const u8) bool {
    return std.fs.path.isAbsolute(path) and is_served(std.fs.path.extension(path));
}

/// Whether the file at `path` is of a story that can be played: one of its own, or a story test.
pub fn can_play(path: []const u8) bool {
    return is_running() and std.fs.path.isAbsolute(path) and
        (serves(path) or is_story_test(std.fs.path.extension(path)));
}

pub fn is_story_test(extension: []const u8) bool {
    return std.ascii.eqlIgnoreCase(extension, ".krtest");
}

/// Whether the service can be asked about the file at `path`, which has to be one on the disk.
fn is_asked(extension: []const u8, path: []const u8) bool {
    if (!is_served(extension) or !std.fs.path.isAbsolute(path)) return false;
    return start();
}

/// Starts the service unless it runs; whether it does.
pub fn start() bool {
    if (service == .off) {
        service = if (calls.kreate_service_start(&service_host)) .running else .failed;
        if (service == .failed) log(.of("the system doesn't give kreate its memory"));
    }
    return service == .running;
}

fn place_of(path: []const u8, text: []const u8, offset: usize) boundary.Place {
    assert(offset <= text.len);
    return .{ .path = .of(path), .text = .of(text), .offset = offset };
}

pub fn stop() void {
    if (service == .running) calls.kreate_service_stop();
    service = .off;
}

pub fn document_opened(
    _: *anyopaque,
    extension: []const u8,
    path: []const u8,
    text: []const u8,
) void {
    _ = tell(extension, path, text);
}

/// Has the service know the text of a file; false for one that isn't on the disk.
pub fn tell(extension: []const u8, path: []const u8, text: []const u8) bool {
    if (!is_asked(extension, path)) return false;
    calls.kreate_service_put(.of(path), .of(text));
    return true;
}

pub fn hover(
    _: *anyopaque,
    extension: []const u8,
    path: []const u8,
    text: []const u8,
    offset: usize,
) ?sdk.language.HoverResult {
    if (offset > text.len or !is_asked(extension, path)) return null;
    var shown: Bytes = .empty;
    const place = place_of(path, text, offset);
    return switch (calls.kreate_service_hover(&place, &shown)) {
        .pending => null,
        // fizzy takes no text for "nothing to say".
        .nothing => .{ .text = "" },
        .found => .{ .text = shown.slice() },
    };
}

/// The items fizzy was last given.
var items: [boundary.items_max]Item = undefined;

pub fn completion(
    _: *anyopaque,
    extension: []const u8,
    path: []const u8,
    text: []const u8,
    offset: usize,
) ?[]const Item {
    if (offset > text.len or !is_asked(extension, path)) return null;
    var found: boundary.Items = .empty;
    const place = place_of(path, text, offset);
    if (calls.kreate_service_complete(&place, &found) != .found) return null;
    assert(found.len > 0 and found.len <= items.len);
    for (found.slice(), items[0..@intCast(found.len)]) |*item, *shown| {
        shown.* = .{
            .label = item.label.slice(),
            .insert_text = item.label.slice(),
            .replace_start = item.start,
            .replace_end = item.end,
            .kind = kind_of(item.kind),
            .detail = item.detail.slice(),
            .documentation = item.documentation.slice(),
        };
    }
    return items[0..@intCast(found.len)];
}

fn kind_of(kind: boundary.ItemKind) sdk.language.CompletionKind {
    return switch (kind) {
        .function => .function,
        .variable => .variable,
        .field => .field,
        .type => .type_,
        .folder => .module,
        .keyword => .keyword,
        .value => .constant,
        .other => .other,
    };
}

pub fn definition(
    _: *anyopaque,
    extension: []const u8,
    path: []const u8,
    text: []const u8,
    offset: usize,
) ?sdk.language.DefinitionLocation {
    if (offset > text.len or !is_asked(extension, path)) return null;
    var location: boundary.Location = .{};
    const place = place_of(path, text, offset);
    if (calls.kreate_service_define(&place, &location) != .found) return null;
    // fizzy asks when the person goes there.
    const from = editor.place_of(path, text, offset);
    travel.note(&from, &.{
        .path = location.path.slice(),
        .line = location.line,
        .column = location.column,
    });
    return .{
        .path = location.path.slice(),
        .line = location.line,
        .character = location.column,
    };
}

pub fn supports_format(_: *anyopaque, extension: []const u8) bool {
    return is_served(extension);
}

/// Null too for a file that has its layout, or can't be laid out for a syntax error.
pub fn format(
    _: *anyopaque,
    extension: []const u8,
    path: []const u8,
    text: []const u8,
) ?[]const u8 {
    if (!is_asked(extension, path)) return null;
    var formatted: Bytes = .empty;
    const place = place_of(path, text, 0);
    if (calls.kreate_service_format(&place, &formatted) != .found) return null;
    return formatted.slice();
}

/// Has the plugin hear what a story depends on beside the texts it is asked about.
pub fn listen(host: *sdk.Host, owner: *sdk.Plugin) !void {
    const Handler = @FieldType(sdk.events.Subscription, "handler");
    const heard = [_]struct { []const u8, Handler }{
        .{ "fizzy.document.changed", document_changed },
        .{ "fizzy.document.closed", document_closed },
        .{ "fizzy.files.changed", files_changed },
        .{ "fizzy.folder.closed", folder_closed },
    };
    for (heard) |pair| {
        const event, const handler = pair;
        try host.subscribe(.{ .event = event, .owner = owner, .handler = handler });
    }
}

/// The text of an open file settled after an edit, such as one in a tab that isn't shown.
fn document_changed(_: *anyopaque, event: sdk.events.Event) void {
    var arena_state: std.heap.ArenaAllocator = .init(sdk.allocator());
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const changed = sdk.events.parse(sdk.events.Path, arena, event) catch return;
    if (!is_asked(std.fs.path.extension(changed.path), changed.path)) return;
    const document = sdk.host().docFromPath(changed.path) orelse return;
    const read = document.owner.documentBytes(document, changed.path, arena) catch return;
    calls.kreate_service_put(.of(changed.path), .of(read orelse return));
    outline.text_changed(changed.path);
    search.text_changed();
}

fn document_closed(_: *anyopaque, event: sdk.events.Event) void {
    if (service != .running) return;
    var arena: std.heap.ArenaAllocator = .init(sdk.allocator());
    defer arena.deinit();
    const closed = sdk.events.parse(sdk.events.Path, arena.allocator(), event) catch return;
    calls.kreate_service_close(.of(closed.path));
}

fn files_changed(_: *anyopaque, event: sdk.events.Event) void {
    if (service != .running) return;
    var arena: std.heap.ArenaAllocator = .init(sdk.allocator());
    defer arena.deinit();
    const Changed = sdk.events.FilesChanged;
    const changed = sdk.events.parse(Changed, arena.allocator(), event) catch return;
    if (changed.truncated) return calls.kreate_service_news_everywhere();
    for (changed.events) |change| {
        // A folder takes the files in it along.
        const is_file = change.object == .file;
        const extension = std.fs.path.extension(change.path);
        if (is_file and !is_served(extension) and !is_players(extension)) continue;
        calls.kreate_service_news(.of(change.path));
    }
}

/// Whether the player has such files, and the language server doesn't: the languages' catalogs
/// and the story tests.
fn is_players(extension: []const u8) bool {
    return std.mem.eql(u8, extension, ".po") or std.mem.eql(u8, extension, ".krtest");
}

fn folder_closed(_: *anyopaque, _: sdk.events.Event) void {
    if (service == .running) calls.kreate_service_leave();
}

test "the files of a story are served, and no others" {
    for ([_][]const u8{ ".krt", ".KRT", ".kreate", ".ziggy", ".ziggy-schema" }) |extension| {
        try std.testing.expect(is_served(extension));
    }
    for ([_][]const u8{ "", ".zig", ".krtest", "krt" }) |extension| {
        try std.testing.expect(!is_served(extension));
    }
    // Nothing starts for a text that was never saved.
    try std.testing.expect(!is_asked(".krt", ""));
    try std.testing.expectEqual(Service.off, service);
}
