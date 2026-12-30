//! Code actions (spec §11.5.7): what an editor offers on a diagnostic. An error whose link knows
//! the fix (§13.2.10) has the edit that makes it; a note of the information list, which no one
//! edit settles, a place to look at. The editor can't go there by itself, so that is a command
//! that asks the server to have the place shown.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const lsp = @import("lsp");
const note_places = @import("note_places.zig");
const publishing = @import("publishing.zig");
const ranges = @import("ranges.zig");
const reports_module = @import("reports.zig");
const Server = @import("server.zig").Server;

const types = lsp.types;
const Allocator = std.mem.Allocator;
const CodeAction = types.CodeAction;
const Diagnostic = compiler.story_diagnostics.Diagnostic;
const Edit = compiler.story_diagnostics.Edit;
const Filed = reports_module.Filed;
const Note = compiler.story_notes.Note;
const Reports = reports_module.Reports;
const Span = ranges.Span;

/// The command that shows a place, given as an LSP `Location`.
pub const show_command = "kreate.show";

/// Which actions the editor asked for.
const Wanted = struct { fixes: bool, places: bool };

fn wanted_of(server: *const Server, only: ?[]const CodeAction.Kind) Wanted {
    const kinds = only orelse return .{ .fixes = true, .places = server.shows_places };
    for (kinds) |kind| {
        // The empty kind holds every other. A place to look at has none.
        if (kind == .quickfix or kind == .empty) return .{ .fixes = true, .places = false };
    }
    return .{ .fixes = false, .places = false };
}

/// The actions on what the last link says between two positions of the open file in `slot`,
/// whose story is the one at `index` and has no change that waits for its link.
pub fn find(
    server: *Server,
    index: u32,
    slot: u32,
    params: *const CodeAction.Params,
) Allocator.Error![]const CodeAction.Result {
    const story = &server.stories.stories[index];
    assert(story.changed_at == null);
    const link = story.last orelse return &.{};
    const wanted = wanted_of(server, params.context.only);
    if (!wanted.fixes) return &.{};
    const path = server.stories.path_in_story(&server.documents, slot);
    const reports = try publishing.reports_on(server, index, link);
    const file = reports.index_of(path) orelse return &.{};
    const text = reports.entries[file].bytes;
    var finding: Finding = .{
        .server = server,
        .reports = &reports,
        .asked = .{
            .start = ranges.offset_at(text, params.range.start, server.encoding),
            .end = ranges.offset_at(text, params.range.end, server.encoding),
        },
        .file = file,
    };
    for (reports.filed.items) |*filed| {
        if (filed.file != file or !finding.is_asked(filed)) continue;
        switch (filed.source) {
            .other => {},
            .item => |item| try finding.add_fixes(filed, item),
            .note => |note| if (wanted.places) try finding.add_places(link, note),
        }
    }
    return finding.actions.items;
}

const Finding = struct {
    server: *Server,
    reports: *const Reports,
    /// What the editor asked about, in the file.
    asked: Span,
    file: u32,
    actions: std.ArrayList(CodeAction.Result) = .empty,

    /// Whether the diagnostic, or the name it corrects, stands where the editor asked.
    fn is_asked(finding: *const Finding, filed: *const Filed) bool {
        const text = finding.reports.entries[finding.file].bytes;
        const encoding = finding.server.encoding;
        const range = filed.diagnostic.range;
        const start = ranges.offset_at(text, range.start, encoding);
        const end = ranges.offset_at(text, range.end, encoding);
        if (finding.touches(start, end)) return true;
        if (filed.source != .item) return false;
        const edit = filed.source.item.nearly orelse return false;
        return finding.touches(edit.start, edit.end);
    }

    fn touches(finding: *const Finding, start: u32, end: u32) bool {
        assert(start <= end);
        return start <= finding.asked.end and end >= finding.asked.start;
    }

    fn add_fixes(finding: *Finding, filed: *const Filed, item: *const Diagnostic) !void {
        const is_only = item.nearly == null or item.addition == null;
        if (item.nearly) |edit| {
            const text = finding.text_of(edit) orelse return;
            const title = try std.fmt.allocPrint(finding.arena(), "Change '{s}' to '{s}'", .{
                text[edit.start..edit.end], edit.text,
            });
            try finding.add_fix(filed, title, edit, is_only);
        }
        if (item.addition) |edit| {
            const title = try std.fmt.allocPrint(finding.arena(), "Add {s} to {s}", .{
                std.mem.trim(u8, edit.text, ", \n"), edit.path,
            });
            try finding.add_fix(filed, title, edit, is_only);
        }
    }

    fn add_fix(
        finding: *Finding,
        filed: *const Filed,
        title: []const u8,
        edit: Edit,
        is_only: bool,
    ) Allocator.Error!void {
        const reports = finding.reports;
        const text = finding.text_of(edit) orelse return;
        const span: Span = .{ .start = edit.start, .end = edit.end };
        const edits = try finding.arena().alloc(types.TextEdit, 1);
        edits[0] = .{
            .range = ranges.range_of(text, span, reports.encoding),
            .newText = edit.text,
        };
        var changes: std.json.ArrayHashMap([]const types.TextEdit) = .{};
        const uri = reports.uris[reports.index_of(edit.path).?];
        try changes.map.put(finding.arena(), uri, edits);
        const diagnostics = try finding.arena().dupe(types.Diagnostic, &.{filed.diagnostic});
        try finding.add(.{
            .title = title,
            .kind = .quickfix,
            .diagnostics = diagnostics,
            .isPreferred = is_only,
            .edit = .{ .changes = changes },
        });
    }

    /// The file that `edit` changes, as it was linked.
    fn text_of(finding: *const Finding, edit: Edit) ?[]const u8 {
        const file = finding.reports.index_of(edit.path) orelse return null;
        const text = finding.reports.entries[file].bytes;
        assert(edit.start <= edit.end and edit.end <= text.len);
        return text;
    }

    fn add_places(
        finding: *Finding,
        link: *const @import("open_story.zig").Link,
        note: Note,
    ) Allocator.Error!void {
        const reports = finding.reports;
        const linked = &link.linking.?.story.?;
        var buffer: [note_places.places_max]note_places.Place = undefined;
        for (note_places.of(linked, note, &buffer)) |place| {
            const path = linked.files[place.file].path;
            const file = reports.index_of(path).?;
            const at: @import("core").source_place.Place = .{
                .line = place.line,
                .column = place.column,
            };
            const location: types.Location = .{
                .uri = reports.uris[file],
                .range = reports.range_at(reports.entries[file], at),
            };
            const title = try std.fmt.allocPrint(finding.arena(), "Go to {s}:{d}", .{
                path, place.line,
            });
            const arguments = try finding.arena().alloc(std.json.Value, 1);
            arguments[0] = try value_of(finding.arena(), location);
            try finding.add(.{
                .title = title,
                .command = .{ .title = title, .command = show_command, .arguments = arguments },
            });
        }
    }

    fn add(finding: *Finding, action: CodeAction) Allocator.Error!void {
        try finding.actions.append(finding.arena(), .{ .code_action = action });
    }

    fn arena(finding: *const Finding) Allocator {
        return finding.reports.arena;
    }
};

/// `location` as a command's argument.
fn value_of(arena: Allocator, location: types.Location) Allocator.Error!std.json.Value {
    const text = try std.json.Stringify.valueAlloc(arena, location, .{});
    return std.json.parseFromSliceLeaky(std.json.Value, arena, text, .{}) catch
        return error.OutOfMemory;
}

/// The place that the arguments of `show_command` give, or null for what are none.
pub fn location_of(arena: Allocator, arguments: ?[]const std.json.Value) ?types.Location {
    const list = arguments orelse return null;
    if (list.len != 1) return null;
    const options: std.json.ParseOptions = .{ .ignore_unknown_fields = true };
    return std.json.parseFromValueLeaky(types.Location, arena, list[0], options) catch null;
}
