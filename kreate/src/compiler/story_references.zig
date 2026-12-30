//! The paths for the host in data (spec §3.6.8, §13.2.7): a string marked `kreate: area` or
//! `kreate: character`, and each key of a map so marked, is a kreate path that the linker
//! resolves from the story's root, as a script's path steps: into a folder, an area or a
//! character, name by name. It must end at an area or a character, as marked.
//!
//! A broken one is reported in the data file; one that ends at a declaration of another kind
//! is reported at that declaration as well, the one it should name.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const unit_module = @import("unit.zig");
const unit_names = @import("unit_names.zig");
const story_import = @import("story_import.zig");
const story_diagnostics = @import("story_diagnostics.zig");
const story_tree = @import("story_tree.zig");
const story_resolve = @import("story_resolve.zig");
const story_data = @import("story_data.zig");
const story_documents = @import("story_documents.zig");
const story_files = @import("story_files.zig");
const story_suggestions = @import("story_suggestions.zig");
const kreate_data = @import("kreate_data");

const Nearest = core.nearest.Nearest;
const Sink = story_diagnostics.Sink;
const Place = story_diagnostics.Place;
const DeclarationKind = unit_module.DeclarationKind;
const Imported = story_import.Imported;
const Tree = story_tree.Tree;
const Target = story_tree.Target;
const Documents = story_documents.Documents;

/// Checks each path for the host in each data file that read.
pub fn check(
    imported: *const Imported,
    tree: *const Tree,
    documents: *const Documents,
    sink: *Sink,
) void {
    assert(documents.reads.len == tree.data_files.len);
    assert(tree.folders.len >= 1 and tree.folders[0].parent == story_tree.none);
    for (tree.data_files, documents.reads) |data_file, *maybe_read| {
        const read = if (maybe_read.*) |*it| it else continue;
        const file = imported.listing.files[data_file.document];
        for (read.found.list()) |name| {
            const kind: DeclarationKind = switch (name.kind) {
                .area => .area,
                .character => .character,
                .declared, .used, .plural, .template => continue,
            };
            _ = follow(imported, tree, sink, file, read, name, kind);
        }
    }
}

/// The declaration the path `name` of `read`, in `file`, names, if it is of `kind`: else null,
/// and the diagnostic says where it breaks.
pub fn follow(
    imported: *const Imported,
    tree: *const Tree,
    sink: *Sink,
    file: story_files.File,
    read: *const story_data.Read,
    name: kreate_data.StoryName,
    kind: DeclarationKind,
) ?u32 {
    assert(name.kind == .area or name.kind == .character);
    assert(kind == .area or kind == .character);
    var buffer: [limits.text_value_bytes_max]u8 = undefined;
    const context: Context = .{
        .imported = imported,
        .tree = tree,
        .sink = sink,
        .file = file,
        .start = read.document.node(name.node).start,
        .text = name.path_text(&read.document, &buffer),
        .kind = kind,
    };
    return check_path(&context);
}

const Context = struct {
    imported: *const Imported,
    tree: *const Tree,
    sink: *Sink,
    /// The data file, and the byte of it the string or key starts at.
    file: story_files.File,
    start: u32,
    text: []const u8,
    /// What the path must name.
    kind: DeclarationKind,

    /// `'table.moth' names no area: ` and `tail`'s words, in the data file.
    fn report(
        context: *const Context,
        code: story_diagnostics.Code,
        tail: []const u8,
        nearly: ?story_diagnostics.Edit,
    ) void {
        assert(tail.len > 0);
        var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        // A quoted path, cut, a kind and the tail's words, themselves bounded, fit.
        unit_names.write_quoted(&writer, "", context.text) catch unreachable;
        writer.print(" names no {t}: ", .{context.kind}) catch unreachable;
        const room = writer.buffer.len - writer.end;
        writer.writeAll(tail[0..@min(tail.len, room)]) catch unreachable;
        context.sink.put(.{
            .path = context.file.path,
            .code = code,
            .place = context.place(),
            .message = writer.buffered(),
            .nearly = nearly,
        });
    }

    fn place(context: *const Context) Place {
        return story_data.place_of(context.file.bytes, context.start);
    }

    /// The edit that writes what `name`, at byte `offset` of the path, was meant to be of the
    /// names in `namespace`.
    fn nearly_in(
        context: *const Context,
        namespace: story_tree.Namespace,
        name: []const u8,
        offset: u32,
    ) ?story_diagnostics.Edit {
        assert(offset + name.len <= context.text.len);
        const text = context.text;
        const whole = story_suggestions.text_span(context.file.bytes, context.start, text) orelse
            return null;
        if (name.len == 0 or !context.sink.has_room()) return null;
        var nearest: Nearest = .init(name);
        story_suggestions.offer_scope(&nearest, context.tree, namespace, null);
        const start = whole.start + offset;
        const span: story_suggestions.Span = .{
            .start = start,
            .end = start + @as(u32, @intCast(name.len)),
        };
        return story_suggestions.edit_at(&nearest, context.file.path, span);
    }
};

/// Follows the path from the root, a name at a time, and reports where it breaks: the
/// declaration it ends at, if that is of the kind the marker says.
fn check_path(context: *const Context) ?u32 {
    const tree = context.tree;
    var tail_buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var tail: std.Io.Writer = .fixed(&tail_buffer);
    if (!is_dotted(context.text)) {
        context.report(.unresolved_name, "names joined by dots make a path", null);
        return null;
    }
    var names = std.mem.splitScalar(u8, context.text, '.');
    var outer: ?Target = null;
    var outer_name: []const u8 = "";
    var steps: u32 = 0;
    var offset: u32 = 0;
    while (names.next()) |name| : (steps += 1) {
        // Each name takes a byte at least, so the names end.
        assert(steps < context.text.len);
        const namespace = if (outer) |it|
            story_resolve.namespace_inside(tree, it) orelse {
                write_is(&tail, tree, outer_name, it) catch unreachable;
                context.report(.reference_form, tail.buffered(), null);
                return null;
            }
        else
            tree.folder_namespace(0);
        const id = tree.find_string(name);
        outer = (if (id) |it| tree.find(namespace, it) else null) orelse {
            // A name and a scope's, each cut, and a few words fit.
            unit_names.write_quoted(&tail, "", name) catch unreachable;
            tail.writeAll(" is not declared") catch unreachable;
            if (outer) |it| {
                tail.print(" in {s} ", .{story_resolve.noun_of(tree, it)}) catch unreachable;
                unit_names.write_quoted(&tail, "", outer_name) catch unreachable;
            }
            const nearly = context.nearly_in(namespace, name, offset);
            context.report(.unresolved_name, tail.buffered(), nearly);
            return null;
        };
        outer_name = name;
        offset += @intCast(name.len + 1);
    }
    const target = outer.?;
    if (!check_kind(context, target, outer_name)) return null;
    assert(target.kind == .declaration);
    return target.index;
}

/// Whether the path ends at `target`, named `name`, an area or a character, as the marker
/// says.
fn check_kind(context: *const Context, target: Target, name: []const u8) bool {
    const tree = context.tree;
    if (target.kind == .declaration and tree.declarations[target.index].kind == context.kind) {
        return true;
    }
    var tail_buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var tail: std.Io.Writer = .fixed(&tail_buffer);
    write_is(&tail, tree, name, target) catch unreachable;
    if (target.kind != .declaration) {
        context.report(.reference_form, tail.buffered(), null);
        return false;
    }
    const declaration = tree.declarations[target.index];
    const declaration_path = context.imported.listing.files[declaration.file].path;
    // A path, cut, and a place fit after a name and a noun.
    tail.writeAll(", at ") catch unreachable;
    story_tree.write_path(&tail, declaration_path) catch unreachable;
    tail.print(":{d}:{d}", .{ declaration.place.line, declaration.place.column }) catch
        unreachable;
    context.report(.reference_form, tail.buffered(), null);

    // `'pip' is a variable, and cast.ziggy:2:5 names it as a character`, at the declaration.
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    write_is(&writer, tree, name, target) catch unreachable;
    writer.writeAll(", and ") catch unreachable;
    story_tree.write_path(&writer, context.file.path) catch unreachable;
    writer.print(":{d}:{d} names it as {s} {t}", .{
        context.place().line,
        context.place().column,
        article_of(@tagName(context.kind)),
        context.kind,
    }) catch unreachable;
    context.sink.add(declaration_path, .reference_form, declaration.place, writer.buffered());
    return false;
}

/// `'cards' is a data file`, `'pip' is a variable`, `'table' is a folder`.
fn write_is(
    writer: *std.Io.Writer,
    tree: *const Tree,
    name: []const u8,
    target: Target,
) std.Io.Writer.Error!void {
    const noun = story_resolve.noun_of(tree, target);
    assert(noun.len > 0);
    try unit_names.write_quoted(writer, "", name);
    try writer.print(" is {s} {s}", .{ article_of(noun), noun });
}

fn article_of(noun: []const u8) []const u8 {
    assert(noun.len > 0);
    return if (std.mem.indexOfScalar(u8, "aeiou", noun[0]) == null) "a" else "an";
}

/// Whether `text` is names joined by dots: no empty name, at either end or between dots.
fn is_dotted(text: []const u8) bool {
    if (text.len == 0) return false;
    if (text[0] == '.' or text[text.len - 1] == '.') return false;
    return std.mem.indexOf(u8, text, "..") == null;
}
