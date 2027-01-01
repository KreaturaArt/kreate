//! Paths into data (spec §3.6.2, §13.2.7): a script's dot path, resolved up to a data file,
//! an item or a typed parameter (story_resolve.zig), follows the schema and the shipped
//! document field by field. A struct steps into its field, a map into its entry (whose key
//! the shipped document must have, for every map), and a value that holds an item of a keyed
//! map's enum into the item's entry, in whatever data file the map stands.
//!
//! The rest are errors: a field or key that isn't there, a name step into an array or a
//! scalar, a step into an item whose enum isn't a keyed map, and reaching `any` (but one
//! marked `kreate: item`), a path for the host or a case of an unmarked union. A typed
//! parameter's item is known only by its enum, so its steps follow the schema alone.
//!
//! A variable's steps wait for its type (story_types.zig): `check_variables` follows them
//! after, from an item of a keyed map's enum or a data value. A step into a variable that
//! holds a number, a truth value or a text is an error; one whose type isn't known is left
//! to the run.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const kreate_data = @import("kreate_data");
const unit_module = @import("unit.zig");
const unit_names = @import("unit_names.zig");
const story_import = @import("story_import.zig");
const story_diagnostics = @import("story_diagnostics.zig");
const story_tree = @import("story_tree.zig");
const story_resolve = @import("story_resolve.zig");
const story_forms = @import("story_forms.zig");
const story_documents = @import("story_documents.zig");
const story_files = @import("story_files.zig");
const story_suggestions = @import("story_suggestions.zig");
const story_types = @import("story_types.zig");

const Nearest = core.nearest.Nearest;
const Sink = story_diagnostics.Sink;
const Place = story_diagnostics.Place;
const Reference = unit_module.Reference;
const Imported = story_import.Imported;
const Tree = story_tree.Tree;
const Resolved = story_resolve.Resolved;
const Resolution = story_resolve.Resolution;
const Documents = story_documents.Documents;
const KeyedMap = story_documents.KeyedMap;
const Marker = kreate_data.schema.Marker;
const Schema = kreate_data.schema.Schema;
const Document = kreate_data.document.Document;
const none = story_tree.none;
const no_node = kreate_data.document.none;

/// Where a reference's path into data ends, when it is one and checked: the data file, the
/// schema type, and the marker of the field or root it reached. Else `data_file` is `none`.
pub const PathEnd = struct {
    data_file: u32 = none,
    type: u32 = none,
    /// The shipped value there, or `no_node` where only the type is known.
    node: u32 = no_node,
    marker: Marker = .{},
};

/// Where a path stands: a type of a data file's schema, and the shipped value there, if the
/// path knows it.
pub const Cursor = struct {
    data_file: u32,
    type: u32,
    /// The value in the document, or `no_node` where only the type is known.
    node: u32,
    /// The marker of the field, or the root, the value stands for.
    marker: Marker = .{},
    /// The field it is the value of, a member of the schema, or `none`.
    member: u32 = none,
    /// The name the path reached it by, for messages.
    name: []const u8,
};

/// One unit's paths being followed.
const Context = struct {
    tree: *const Tree,
    resolved: *const Resolved,
    facts: []const story_forms.Facts,
    documents: *const Documents,
    sink: *Sink,
    unit: unit_module.Unit,
    unit_index: u32,
    file: story_files.File,
    reference: Reference = undefined,
    /// Which of the reference's names is being stepped into.
    position: u32 = 0,
    /// Whether what doesn't step on is told: not while an editor's path is followed, which
    /// has no unit and no reference.
    is_quiet: bool = false,

    fn name(context: *const Context, position: u32) []const u8 {
        assert(position < context.reference.names_count);
        const reference = context.reference;
        const local = context.unit.reference_names[reference.names_start + position];
        return context.tree.strings.get(context.tree.story_string(context.unit_index, local));
    }

    fn read(context: *const Context, data_file: u32) *const story_data_read {
        return &context.documents.reads[data_file].?;
    }

    /// `'NAME'`, then `tail`.
    fn report(context: *Context, quoted: []const u8, prefix: []const u8, tail: []const u8) void {
        assert(tail.len > 0);
        if (context.is_quiet) return;
        var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        // A name, cut, and a few words fit.
        unit_names.write_quoted(&writer, prefix, quoted) catch unreachable;
        writer.writeAll(tail) catch unreachable;
        context.add(writer.buffered(), null);
    }

    /// `'x' is not a field of 'Card'` and the like: two names, then `tail`.
    fn report_two(
        context: *Context,
        first: []const u8,
        middle: []const u8,
        second: []const u8,
        nearest: ?*const Nearest,
    ) void {
        if (context.is_quiet) return;
        var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        // Two names, cut, and a few words fit.
        unit_names.write_quoted(&writer, "", first) catch unreachable;
        writer.writeAll(middle) catch unreachable;
        unit_names.write_quoted(&writer, "", second) catch unreachable;
        context.add(writer.buffered(), nearest);
    }

    /// `nearest` was offered what the name being stepped into could have been.
    fn add(context: *Context, message: []const u8, nearest: ?*const Nearest) void {
        assert(!context.is_quiet and message.len > 0);
        const position = context.unit.position(context.reference.position);
        const file = context.file;
        var nearly: ?story_diagnostics.Edit = null;
        if (nearest) |it| {
            const offset = position.offset;
            const span = story_suggestions.step_span(file.bytes, offset, context.position);
            nearly = story_suggestions.edit_at(it, file.path, span);
        }
        context.sink.put(.{
            .path = file.path,
            .code = .data,
            .place = .{ .line = position.line, .column = position.column },
            .message = message,
            .nearly = nearly,
        });
    }
};

const story_data_read = @import("story_data.zig").Read;

/// Follows every path of `imported`'s units into the data of `documents`, and gives each
/// reference's end to `ends`, in `resolved`'s order.
pub fn check(
    imported: *const Imported,
    tree: *const Tree,
    resolved: *const Resolved,
    facts: []const story_forms.Facts,
    documents: *const Documents,
    ends: []PathEnd,
    sink: *Sink,
) void {
    assert(facts.len == tree.declarations.len);
    assert(documents.reads.len == tree.data_files.len);
    assert(ends.len == resolved.resolutions.len);
    @memset(ends, .{});
    for (0..imported.units.len) |unit_index| {
        const file = imported.units[unit_index].file;
        var context: Context = .{
            .tree = tree,
            .resolved = resolved,
            .facts = facts,
            .documents = documents,
            .sink = sink,
            .unit = imported.unit(@intCast(unit_index)),
            .unit_index = @intCast(unit_index),
            .file = imported.listing.files[file],
        };
        for (context.unit.references, 0..) |reference, local| {
            const found = resolved.resolution(@intCast(unit_index), @intCast(local));
            if (found.kind == .unresolved) continue;
            context.reference = reference;
            const start = start_of(&context, found) orelse continue;
            const end = follow(&context, start, found.names_taken) orelse continue;
            ends[resolved.unit_reference_starts[unit_index] + local] = .{
                .data_file = end.data_file,
                .type = end.type,
                .node = end.node,
                .marker = end.marker,
            };
        }
    }
}

/// Follows the paths that step into a variable, by the variable's type in `types`, and
/// gives each its end in `ends`. A path's value read before, by `types`, stays unknown.
pub fn check_variables(
    imported: *const Imported,
    tree: *const Tree,
    resolved: *const Resolved,
    facts: []const story_forms.Facts,
    documents: *const Documents,
    types: []const story_types.Type,
    ends: []PathEnd,
    sink: *Sink,
) void {
    assert(types.len == tree.declarations.len);
    assert(ends.len == resolved.resolutions.len);
    for (0..imported.units.len) |unit_index| {
        const file = imported.units[unit_index].file;
        var context: Context = .{
            .tree = tree,
            .resolved = resolved,
            .facts = facts,
            .documents = documents,
            .sink = sink,
            .unit = imported.unit(@intCast(unit_index)),
            .unit_index = @intCast(unit_index),
            .file = imported.listing.files[file],
        };
        for (context.unit.references, 0..) |reference, local| {
            const found = resolved.resolution(@intCast(unit_index), @intCast(local));
            if (found.kind != .declaration) continue;
            if (found.names_taken == reference.names_count) continue;
            if (tree.declarations[found.index].kind != .variable) continue;
            // An effect's target with fields is the form check's error.
            if (reference.form_of() != .value) continue;
            context.reference = reference;
            const start = variable_start_of(&context, found, types[found.index]) orelse continue;
            const end = follow(&context, start, found.names_taken) orelse continue;
            ends[resolved.unit_reference_starts[unit_index] + local] = .{
                .data_file = end.data_file,
                .type = end.type,
                .node = end.node,
                .marker = end.marker,
            };
        }
    }
}

/// Where a path starts that steps from a variable to `next`, by the variable's type: an item's
/// entry, known by its enum alone, or a data value's type. Null after `'n' has no fields, so
/// no 'x'`, or for a type the run must find out.
fn variable_start(
    context: *Context,
    variable_name: []const u8,
    next: []const u8,
    the_type: story_types.Type,
) ?Cursor {
    switch (the_type.kind) {
        .set => {
            // A set of items of more than one enum: the run finds the item's.
            if (the_type.index == none) return null;
            const map = keyed_map_or_report(context, the_type.index, variable_name, "") orelse
                return null;
            return .{
                .data_file = map.data_file,
                .type = map.entry_type,
                .node = no_node,
                .name = variable_name,
            };
        },
        .data => return .{
            .data_file = the_type.index,
            .type = the_type.schema_type,
            .node = no_node,
            .name = variable_name,
        },
        .whole, .decimal, .truth, .text, .plural => {
            context.report_two(variable_name, " has no fields, so no ", next, null);
            return null;
        },
        .unknown => return null,
    }
}

/// The same for the context's reference, which `found` takes some names of.
fn variable_start_of(
    context: *Context,
    found: Resolution,
    the_type: story_types.Type,
) ?Cursor {
    assert(found.names_taken < context.reference.names_count);
    const name = context.name(found.names_taken - 1);
    return variable_start(context, name, context.name(found.names_taken), the_type);
}

/// Where a path into data starts, if this one is one: a data file that read, an item with
/// fields, or a typed parameter with fields.
fn start_of(context: *Context, found: Resolution) ?Cursor {
    switch (found.kind) {
        .data_file => return document_start(context, found.index, context.name(0)),
        .declaration => {
            if (found.names_taken == context.reference.names_count) return null;
            return held_start(context, found.index, context.name(found.names_taken - 1));
        },
        .unresolved, .folder, .event => return null,
    }
}

fn document_start(context: *const Context, data_file: u32, name: []const u8) ?Cursor {
    const read = context.documents.reads[data_file] orelse return null;
    return .{
        .data_file = data_file,
        .type = read.schema.root_type,
        .node = Document.root,
        .marker = read.schema.root_marker,
        .name = name,
    };
}

/// The entry that `name` steps on from, an item or a parameter that holds one: the declaration
/// at `index`.
fn held_start(context: *Context, index: u32, name: []const u8) ?Cursor {
    const tree = context.tree;
    const declaration = tree.declarations[index];
    switch (declaration.kind) {
        .item => {
            const map = keyed_map_or_report(context, declaration.scope, name, ".") orelse
                return null;
            const entry = context.documents.entry(tree, map, tree.strings.get(declaration.name));
            // A keyed map's items are its keys.
            assert(entry != null);
            return .{
                .data_file = map.data_file,
                .type = map.entry_type,
                .node = entry.?,
                .name = name,
            };
        },
        .parameter => {
            const enum_index = context.facts[index].parameter_enum;
            if (enum_index == none) return null;
            const map = keyed_map_or_report(context, enum_index, name, "") orelse return null;
            return .{
                .data_file = map.data_file,
                .type = map.entry_type,
                .node = no_node,
                .name = name,
            };
        },
        else => return null,
    }
}

/// The keyed map of the enum at `enum_index`, or null after `'.begins' is an item of
/// 'Moment', an enum without entries`: only a keyed map's enum has them. An item is one, and
/// what holds an item, a parameter or a field, holds one.
fn keyed_map_or_report(
    context: *Context,
    enum_index: u32,
    name: []const u8,
    prefix: []const u8,
) ?KeyedMap {
    if (context.documents.keyed_map(enum_index)) |map| return map;
    if (context.is_quiet) return null;
    const tree = context.tree;
    assert(tree.declarations[enum_index].kind == .@"enum");
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // Two names, cut, and a few words fit.
    unit_names.write_quoted(&writer, prefix, name) catch unreachable;
    const verb = if (prefix.len > 0) " is an item of " else " holds an item of ";
    writer.writeAll(verb) catch unreachable;
    unit_names.write_quoted(&writer, "", tree.strings.get(tree.declarations[enum_index].name)) catch
        unreachable;
    // Only a keyed map's enum has entries.
    writer.writeAll(", an enum without entries") catch unreachable;
    context.add(writer.buffered(), null);
    return null;
}

/// Each name of the path after `taken`, from `start`, then what the path reached: where it
/// ends, or null after the reason it can't be read.
fn follow(context: *Context, start: Cursor, taken: u32) ?Cursor {
    assert(taken >= 1 and taken <= context.reference.names_count);
    const cursor = walk(context, start, taken) orelse return null;
    return if (check_reached(context, cursor)) cursor else null;
}

/// Each name of the path after `taken`, from `start`.
fn walk(context: *Context, start: Cursor, taken: u32) ?Cursor {
    var cursor = start;
    var position = taken;
    while (position < context.reference.names_count) : (position += 1) {
        context.position = position;
        cursor = step(context, cursor, context.name(position)) orelse return null;
    }
    return cursor;
}

/// A linked story as its paths into data are followed, for what an editor points at.
pub const Followed = struct {
    imported: *const Imported,
    tree: *const Tree,
    resolved: *const Resolved,
    facts: []const story_forms.Facts,
    documents: *const Documents,
    types: []const story_types.Type,
    /// Takes nothing, as the paths were checked.
    sink: *Sink,

    /// Where the path of unit `unit_index`'s reference `local` stands after its first
    /// `names_count` names, the last of them a field's or a key's. Null for a path from a
    /// variable whose type only the run knows.
    pub fn cursor_after(
        story: *const Followed,
        unit_index: u32,
        local: u32,
        names_count: u32,
    ) ?Cursor {
        const tree = story.tree;
        const file = story.imported.units[unit_index].file;
        var context: Context = .{
            .tree = tree,
            .resolved = story.resolved,
            .facts = story.facts,
            .documents = story.documents,
            .sink = story.sink,
            .unit = story.imported.unit(unit_index),
            .unit_index = unit_index,
            .file = story.imported.listing.files[file],
        };
        const found = story.resolved.resolution(unit_index, local);
        context.reference = context.unit.references[local];
        assert(found.names_taken < names_count);
        assert(names_count <= context.reference.names_count);
        context.reference.names_count = names_count;
        const is_variable = found.kind == .declaration and
            tree.declarations[found.index].kind == .variable;
        const start = if (is_variable)
            variable_start_of(&context, found, story.types[found.index])
        else
            start_of(&context, found);
        return walk(&context, start orelse return null, found.names_taken);
    }

    /// Where a path stands that ends at `target`, if it may go on into data.
    pub fn cursor_of(story: *const Followed, target: story_tree.Target) ?Cursor {
        const tree = story.tree;
        var context = story.quiet_context();
        switch (target.kind) {
            .folder => return null,
            .data_file => {
                const name = tree.strings.get(tree.data_files[target.index].name);
                return document_start(&context, target.index, name);
            },
            .declaration => {},
        }
        const declaration = tree.declarations[target.index];
        const name = tree.strings.get(declaration.name);
        if (declaration.kind != .variable) return held_start(&context, target.index, name);
        return variable_start(&context, name, "", story.types[target.index]);
    }

    /// Where the path stands that steps from `at` into `name`, if it can.
    pub fn cursor_in(story: *const Followed, at: Cursor, name: []const u8) ?Cursor {
        assert(name.len > 0);
        var context = story.quiet_context();
        return step(&context, at, name);
    }

    /// The value whose fields or entries go on a path that stands at `at`: an item's entry
    /// for an item.
    pub fn entered(story: *const Followed, at: Cursor) ?Cursor {
        var context = story.quiet_context();
        const is_any = context.read(at.data_file).schema.types[at.type].tag == .any;
        return if (is_any) enter_item(&context, at) else at;
    }

    fn quiet_context(story: *const Followed) Context {
        return .{
            .tree = story.tree,
            .resolved = story.resolved,
            .facts = story.facts,
            .documents = story.documents,
            .sink = story.sink,
            .unit = undefined,
            .unit_index = undefined,
            .file = undefined,
            .is_quiet = true,
        };
    }
};

/// The value `name` steps into from `at`, or null after the reason it can't. An item held
/// by `any` is stepped into through its entry.
fn step(context: *Context, at: Cursor, name: []const u8) ?Cursor {
    var cursor = at;
    if (context.read(cursor.data_file).schema.types[cursor.type].tag == .any) {
        cursor = enter_item(context, cursor) orelse return null;
    }
    const read = context.read(cursor.data_file);
    const schema = &read.schema;
    const expected = schema.types[cursor.type];
    switch (expected.tag) {
        .named => {
            const declaration = schema.declarations[expected.child];
            const type_name = schema.declaration_name(expected.child);
            if (declaration.kind == .@"union") {
                if (declaration.marker.kind == .@"enum") {
                    const enum_index = union_enum(context, type_name);
                    _ = keyed_map_or_report(context, enum_index, cursor.name, "");
                    return null;
                }
                context.report(cursor.name, "", " is a case of an unmarked union, not a value");
                return null;
            }
            const member = schema.find_member(expected.child, name) orelse {
                const nearest = nearest_field(schema, expected.child, name);
                context.report_two(name, " is not a field of ", type_name, &nearest);
                return null;
            };
            return .{
                .data_file = cursor.data_file,
                .type = schema.members[member].type,
                .node = member_value(read, cursor.node, member),
                .marker = schema.members[member].marker,
                .member = member,
                .name = name,
            };
        },
        .map => {
            const node = entry_value(&read.document, cursor.node, name);
            if (cursor.node != no_node and node == no_node) {
                const nearest = nearest_entry(&read.document, cursor.node, name);
                context.report_two(cursor.name, " has no entry ", name, &nearest);
                return null;
            }
            return .{
                .data_file = cursor.data_file,
                .type = expected.child,
                .node = node,
                .name = name,
            };
        },
        .slice => {
            const reason = if (cursor.marker.kind == .item)
                " is a set of items, not one item"
            else
                " is an array: '@field' reads its elements by number";
            context.report(cursor.name, "", reason);
            return null;
        },
        .any => {
            // An entry of `{:}any`: no item to step into.
            context.report(cursor.name, "", " is 'any', which only 'kreate: item' makes readable");
            return null;
        },
        .bytes, .int, .float, .bool => {
            context.report_two(cursor.name, " has no fields, so no ", name, null);
            return null;
        },
    }
}

/// What `name` was meant to be of the fields of the struct at `declaration`.
pub fn nearest_field(schema: *const Schema, declaration: u32, name: []const u8) Nearest {
    assert(schema.declarations[declaration].kind == .@"struct");
    var nearest: Nearest = .init(name);
    const first = schema.declarations[declaration].first_member;
    for (schema.members_of(declaration), first..) |_, member| {
        nearest.offer(schema.member_name(@intCast(member)));
    }
    return nearest;
}

/// What `name` was meant to be of the keys of the map at `node`.
pub fn nearest_entry(document: *const Document, node: u32, name: []const u8) Nearest {
    var nearest: Nearest = .init(name);
    const map = document.node(node);
    if (map.tag != .map) return nearest;
    var child = map.first_child;
    for (0..map.child_count) |_| {
        // A key with an escape is no plain name, so it is never suggested.
        const key = document.text(child);
        assert(key.len >= 2);
        nearest.offer(key[1 .. key.len - 1]);
        child = document.node(child).next_sibling;
    }
    assert(child == no_node);
    return nearest;
}

/// An `any` marked `kreate: item NAME` holds an item: its entry, if `NAME` is a keyed map's
/// enum. Any other `any` isn't read.
fn enter_item(context: *Context, cursor: Cursor) ?Cursor {
    assert(context.read(cursor.data_file).schema.types[cursor.type].tag == .any);
    if (cursor.marker.kind != .item) {
        context.report(cursor.name, "", " is 'any', which only 'kreate: item' makes readable");
        return null;
    }
    const tree = context.tree;
    for (context.documents.keyed_maps) |map| {
        const enum_name = tree.strings.get(tree.declarations[map.enum_declaration].name);
        if (!std.mem.eql(u8, enum_name, cursor.marker.name)) continue;
        const document = &context.read(cursor.data_file).document;
        var node: u32 = no_node;
        if (cursor.node != no_node and document.node(cursor.node).tag == .@"enum") {
            node = context.documents.entry(tree, map, document.name(cursor.node)) orelse no_node;
        }
        return .{
            .data_file = map.data_file,
            .type = map.entry_type,
            .node = node,
            .name = cursor.name,
        };
    }
    context.report_two(cursor.name, " holds an item of ", cursor.marker.name, null);
    return null;
}

/// The enum a marked union declares, by its name.
fn union_enum(context: *const Context, name: []const u8) u32 {
    const tree = context.tree;
    for (tree.declarations, 0..) |declaration, index| {
        if (declaration.kind != .@"enum") continue;
        if (std.mem.eql(u8, tree.strings.get(declaration.name), name)) return @intCast(index);
    }
    // A data file's marked union is an enum of the tree.
    unreachable;
}

/// What a path may not end on: `any` (but an item), a path for the host, or a case of an
/// unmarked union. Whether it ends on none of them.
fn check_reached(context: *Context, cursor: Cursor) bool {
    const schema = &context.read(cursor.data_file).schema;
    const reason = no_value(schema, cursor.type, cursor.marker) orelse return true;
    context.report(cursor.name, "", reason);
    return false;
}

/// Why the story can't read what a schema holds of `type_index`, marked `marker` (spec
/// §3.6.4), to stand after its name; or null where it can.
pub fn no_value(schema: *const Schema, type_index: u32, marker: Marker) ?[]const u8 {
    const reached = schema.types[type_index];
    switch (reached.tag) {
        .any => if (marker.kind != .item) {
            return " is 'any', which only 'kreate: item' makes readable";
        },
        .bytes => switch (marker.kind) {
            .area, .character => return " is a path for the host, not a value",
            .template => return " is a text template, which the host renders, not a value",
            .none, .text, .plural, .@"enum", .item, .range => {},
        },
        .named => {
            const declaration = schema.declarations[reached.child];
            if (declaration.kind == .@"union" and declaration.marker.kind != .@"enum") {
                return " is a case of an unmarked union, not a value";
            }
        },
        .int, .float, .bool, .slice, .map => {},
    }
    return null;
}

/// The value of the field `name` of the struct at `node`, or `no_node`: when the node isn't
/// known, is `null`, or leaves an optional field out.
pub fn field_value(document: *const Document, node: u32, name: []const u8) u32 {
    if (node == no_node) return no_node;
    const found = document.node(node);
    if (found.tag != .@"struct") return no_node;
    var child = found.first_child;
    var steps: u32 = 0;
    while (child != no_node) : (child = document.node(child).next_sibling) {
        assert(steps < found.child_count);
        steps += 1;
        if (std.mem.eql(u8, document.name(child), name)) return document.value(child);
    }
    return no_node;
}

/// The value of the field `member` of the struct at `node`, or `no_node`. A field with a
/// default that the struct leaves out reads as that, and a list or a map has a number too, as
/// an empty one (§3.6.4).
pub fn member_value(read: *const story_data_read, node: u32, member: u32) u32 {
    const document = &read.document;
    const schema = &read.schema;
    const written = field_value(document, node, schema.member_name(member));
    if (written != no_node or node == no_node) return written;
    if (document.node(node).tag != .@"struct") return no_node;
    if (schema.default_value(member)) |default| {
        assert(document.has_node(default));
        return default;
    }
    if (!schema.may_be_left_out(member)) return no_node;
    const is_map = schema.types[schema.members[member].type].tag == .map;
    return document.absent(node, if (is_map) .map else .array);
}

/// The first item of the enum that is no key of `document`'s map at `map`, or null.
pub fn missing_item(
    tree: *const story_tree.Tree,
    enum_declaration: u32,
    document: *const Document,
    map: u32,
) ?[]const u8 {
    const found = document.node(map);
    assert(found.tag == .map);
    // Most maps have the items in their order, so the next key is looked at first.
    var next = found.first_child;
    for (tree.declarations) |declaration| {
        if (declaration.kind != .item or declaration.scope != enum_declaration) continue;
        const item = tree.strings.get(declaration.name);
        for (0..found.child_count) |_| {
            const entry = next;
            const sibling = document.node(entry).next_sibling;
            next = if (sibling == no_node) found.first_child else sibling;
            if (has_key(document, entry, item)) break;
        } else return item;
    }
    return null;
}

/// Whether the entry at `entry` of a map is keyed `name`.
fn has_key(document: *const Document, entry: u32, name: []const u8) bool {
    var buffer: [limits.text_value_bytes_max]u8 = undefined;
    const span = document.text(entry);
    // A key the check read fits.
    const key = kreate_data.values.decode_string(.string_escaped, span, &buffer) catch
        unreachable;
    return std.mem.eql(u8, key, name);
}

/// The value of the entry keyed `name` of the map at `node`, or `no_node`.
pub fn entry_value(document: *const Document, node: u32, name: []const u8) u32 {
    if (node == no_node) return no_node;
    const found = document.node(node);
    if (found.tag != .map) return no_node;
    var child = found.first_child;
    var steps: u32 = 0;
    while (child != no_node) : (child = document.node(child).next_sibling) {
        assert(steps < found.child_count);
        steps += 1;
        if (has_key(document, child, name)) return document.value(child);
    }
    return no_node;
}
