//! Every unit reference resolved to what it names (spec §3.3, §3.4, §3.5), and each name that
//! shadows a visible one (§3.2.1). A unit's reference `r` is the story's
//! `unit_reference_starts[unit] + r`.
//!
//! A path's first name is looked up from the inside out: the declarations its scope stands
//! in, then its folder and each enclosing folder up to the root. Each next name is looked up
//! in what the name before it found, while that is a folder, an area or a character. A data
//! file, a variable, a parameter or a function holds a value, so the rest of the path is its
//! fields, which the data step follows (M3.1.6). An item `.x` and an enum `.E` are found in
//! the story-wide namespace, `.E.x` in `E`, and after an item come fields again. An event is
//! one of the five of §8.7, and a `go` setting a name of the `go`'s area.
//!
//! An ambiguous bare `.x` can't reach here: the tree refuses an item or enum name twice in the
//! story (§3.5.2). Whether a reference's form fits what it found is checked later (M3.1.5).

const std = @import("std");
const assert = std.debug.assert;
const unit_module = @import("unit.zig");
const unit_names = @import("unit_names.zig");
const unit_strings = @import("unit_strings.zig");
const memory_carver = @import("memory_carver.zig");
const story_import = @import("story_import.zig");
const story_diagnostics = @import("story_diagnostics.zig");
const story_files = @import("story_files.zig");
const story_suggestions = @import("story_suggestions.zig");
const story_tree = @import("story_tree.zig");

const Carver = memory_carver.Carver;
const Sink = story_diagnostics.Sink;
const Place = story_diagnostics.Place;
const StringId = unit_strings.StringId;
const DeclarationKind = unit_module.DeclarationKind;
const Reference = unit_module.Reference;
const Imported = story_import.Imported;
const Nearest = @import("core").nearest.Nearest;
const Tree = story_tree.Tree;
const Target = story_tree.Target;
const none = story_tree.none;

/// The built-in events (spec §8.7), read only after `on`.
pub const Event = enum(u32) { talk, near, enter, use, happen };

pub const Resolution = struct {
    kind: Kind,
    /// A declaration, a folder or a data file of the tree, or an `Event`.
    index: u32,
    /// How many names of the path lookup took: the rest are fields of a value.
    names_taken: u32,

    pub const Kind = enum(u8) { unresolved, declaration, folder, data_file, event };

    pub const unresolved: Resolution = .{ .kind = .unresolved, .index = none, .names_taken = 0 };

    fn of(target: Target, names_taken: u32) Resolution {
        assert(names_taken >= 1);
        const kind: Kind = switch (target.kind) {
            .declaration => .declaration,
            .folder => .folder,
            .data_file => .data_file,
        };
        return .{ .kind = kind, .index = target.index, .names_taken = names_taken };
    }
};

pub const Resolved = struct {
    resolutions: []const Resolution,
    unit_reference_starts: []const u32,
    /// Whether a name or path stayed unresolved, or a name shadows: such a story doesn't link.
    failed: bool,

    pub fn resolution(resolved: *const Resolved, unit: u32, local: u32) Resolution {
        const start = resolved.unit_reference_starts[unit];
        assert(start + local < resolved.unit_reference_starts[unit + 1]);
        return resolved.resolutions[start + local];
    }
};

const Buffers = struct {
    resolutions: []Resolution,
    unit_reference_starts: []u32,

    fn carve(carver: *Carver, imported: *const Imported) Buffers {
        var references: u32 = 0;
        for (0..imported.units.len) |index| {
            references += @intCast(imported.unit(@intCast(index)).references.len);
        }
        const buffers: Buffers = .{
            .resolutions = carver.take(Resolution, references),
            .unit_reference_starts = carver.take(u32, @intCast(imported.units.len + 1)),
        };
        assert(carver.counting or buffers.resolutions.len == references);
        return buffers;
    }
};

/// The bytes of memory `resolve` needs for `imported`.
pub fn memory_bytes(imported: *const Imported) u64 {
    var carver: Carver = .counting_only;
    _ = Buffers.carve(&carver, imported);
    assert(carver.used > 0);
    return carver.used;
}

/// Resolves every reference of `imported`'s units in `tree`, in `memory`,
/// `memory_bytes(imported)` long, and reports what doesn't resolve and what shadows.
pub fn resolve(
    imported: *const Imported,
    tree: *const Tree,
    memory: []align(memory_carver.alignment_max) u8,
    sink: *Sink,
) Resolved {
    assert(tree.unit_declaration_starts.len == imported.units.len + 1);
    assert(memory.len >= memory_bytes(imported));
    var carver: Carver = .init(memory);
    const buffers: Buffers = .carve(&carver, imported);
    const total_before = sink.total();
    check_shadowing(imported, tree, sink);
    var start: u32 = 0;
    for (0..imported.units.len) |unit_index| {
        const unit = imported.unit(@intCast(unit_index));
        const count: u32 = @intCast(unit.references.len);
        buffers.unit_reference_starts[unit_index] = start;
        var context: Context = .{
            .tree = tree,
            .sink = sink,
            .unit = unit,
            .unit_index = @intCast(unit_index),
            .folder = tree.file_folders[imported.units[unit_index].file],
            .file = imported.listing.files[imported.units[unit_index].file],
            .beside = if (unit_index + 1 == imported.units.len) imported.beside else null,
            .resolutions = buffers.resolutions[start..][0..count],
        };
        if (context.beside) |beside| context.folder = beside.folder;
        for (unit.references, 0..) |reference, local| {
            context.resolutions[local] = resolve_reference(&context, reference, @intCast(local));
        }
        start += count;
    }
    buffers.unit_reference_starts[imported.units.len] = start;
    assert(start == buffers.resolutions.len);
    return .{
        .resolutions = buffers.resolutions,
        .unit_reference_starts = buffers.unit_reference_starts,
        .failed = sink.total() > total_before,
    };
}

/// One unit's references being resolved.
const Context = struct {
    tree: *const Tree,
    sink: *Sink,
    unit: unit_module.Unit,
    unit_index: u32,
    folder: u32,
    file: story_files.File,
    /// Where the names of a unit that isn't the story's are looked up from.
    beside: ?story_import.Beside,
    /// The unit's resolutions, those before the current one filled: a setting reads its
    /// `go`'s.
    resolutions: []Resolution,

    /// The story's id of the name at `position` in `reference`'s path.
    fn name(context: *const Context, reference: Reference, position: u32) StringId {
        assert(position < reference.names_count);
        const local = context.unit.reference_names[reference.names_start + position];
        return context.tree.story_string(context.unit_index, local);
    }

    fn text(context: *const Context, reference: Reference, position: u32) []const u8 {
        return context.tree.strings.get(context.name(reference, position));
    }

    /// The story's declaration `reference` is looked up from, or `none` for its folder.
    fn scope(context: *const Context, reference: Reference) u32 {
        // It has functions without parameters alone, which have no names of their own.
        if (context.beside) |beside| return beside.scope;
        if (reference.scope.is_none()) return none;
        return context.tree.story_declaration(context.unit_index, reference.scope.to_int());
    }

    /// Says that the name at `step` of `reference`'s path names nothing; `nearest` was offered
    /// what could stand there.
    fn report(
        context: *Context,
        reference: Reference,
        step: u32,
        nearest: *const Nearest,
        message: []const u8,
    ) void {
        assert(step < reference.names_count);
        const position = context.unit.position(reference.position);
        const file = context.file;
        const span = story_suggestions.step_span(file.bytes, position.offset, step);
        context.sink.put(.{
            .path = file.path,
            .code = .unresolved_name,
            .place = .{ .line = position.line, .column = position.column },
            .message = message,
            .nearly = story_suggestions.edit_at(nearest, file.path, span),
        });
    }
};

fn resolve_reference(context: *Context, reference: Reference, local: u32) Resolution {
    assert(reference.names_count >= 1);
    return switch (reference.form_of()) {
        .event => resolve_event(context, reference),
        .item, .parameter_type => resolve_item(context, reference),
        .setting => resolve_setting(context, reference, local),
        else => resolve_path(context, reference),
    };
}

/// A name, or a path from a name visible where it stands.
fn resolve_path(context: *Context, reference: Reference) Resolution {
    const tree = context.tree;
    const first = context.name(reference, 0);
    var target = find_visible(tree, context.folder, context.scope(reference), first) orelse {
        var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        // A name, cut, and a few words fit.
        unit_names.write_quoted(&writer, "", tree.strings.get(first)) catch unreachable;
        writer.writeAll(" is not declared") catch unreachable;
        var nearest: Nearest = .init(tree.strings.get(first));
        if (context.sink.has_room()) {
            const scope = context.scope(reference);
            story_suggestions.offer_visible(&nearest, tree, context.folder, scope);
        }
        context.report(reference, 0, &nearest, writer.buffered());
        return .unresolved;
    };
    var taken: u32 = 1;
    while (taken < reference.names_count) : (taken += 1) {
        if (holds_value(tree, target)) break;
        const name = context.name(reference, taken);
        const inside = namespace_inside(tree, target);
        target = (if (inside) |namespace| tree.find(namespace, name) else null) orelse {
            report_not_inside(context, reference, taken, target);
            return .unresolved;
        };
    }
    assert(taken <= reference.names_count);
    return .of(target, taken);
}

/// `'x' is not declared in area 'pier'`: the name at `position` of `reference`'s path isn't
/// one of `outer`'s, which the name before it found.
fn report_not_inside(context: *Context, reference: Reference, position: u32, outer: Target) void {
    assert(position >= 1);
    const tree = context.tree;
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // Two names, cut, and a few words fit.
    unit_names.write_quoted(&writer, "", context.text(reference, position)) catch unreachable;
    writer.print(" is not declared in {s} ", .{noun_of(tree, outer)}) catch unreachable;
    const outer_name = context.text(reference, position - 1);
    unit_names.write_quoted(&writer, "", outer_name) catch unreachable;
    var nearest: Nearest = .init(context.text(reference, position));
    if (namespace_inside(tree, outer)) |namespace| {
        if (context.sink.has_room()) {
            story_suggestions.offer_scope(&nearest, tree, namespace, null);
        }
    }
    context.report(reference, position, &nearest, writer.buffered());
}

/// `.x`, `.Enum` or `.Enum.x`, then fields; or the enum a typed parameter takes.
fn resolve_item(context: *Context, reference: Reference) Resolution {
    const tree = context.tree;
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    const first = tree.find(.items, context.name(reference, 0)) orelse {
        // A name, cut, and a few words fit.
        unit_names.write_quoted(&writer, ".", context.text(reference, 0)) catch unreachable;
        writer.writeAll(" is no item or enum") catch unreachable;
        var nearest: Nearest = .init(context.text(reference, 0));
        if (context.sink.has_room()) {
            story_suggestions.offer_scope(&nearest, tree, .items, null);
        }
        context.report(reference, 0, &nearest, writer.buffered());
        return .unresolved;
    };
    assert(first.kind == .declaration);
    const kind = tree.declarations[first.index].kind;
    if (kind == .item or reference.names_count == 1) return .of(first, 1);
    assert(kind == .@"enum");
    if (tree.find(.items, context.name(reference, 1))) |second| {
        const item = tree.declarations[second.index];
        if (item.kind == .item and item.scope == first.index) return .of(second, 2);
    }
    // Two names, cut, and a few words fit.
    unit_names.write_quoted(&writer, ".", context.text(reference, 1)) catch unreachable;
    writer.writeAll(" is no item of ") catch unreachable;
    unit_names.write_quoted(&writer, "", context.text(reference, 0)) catch unreachable;
    var nearest: Nearest = .init(context.text(reference, 1));
    if (context.sink.has_room()) {
        const offer_items = story_suggestions.offer_items;
        offer_items(&nearest, tree.strings, tree.slots, tree.declarations, first.index);
    }
    context.report(reference, 1, &nearest, writer.buffered());
    return .unresolved;
}

fn resolve_event(context: *Context, reference: Reference) Resolution {
    assert(reference.names_count == 1);
    const name = context.text(reference, 0);
    if (std.meta.stringToEnum(Event, name)) |event| {
        return .{ .kind = .event, .index = @backingInt(event), .names_taken = 1 };
    }
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // A name, cut, and a few words fit.
    unit_names.write_quoted(&writer, "", name) catch unreachable;
    writer.writeAll(" is no event: talk, near, enter, use or happen") catch unreachable;
    var nearest: Nearest = .init(name);
    for (std.meta.fieldNames(Event)) |event| nearest.offer(event);
    context.report(reference, 0, &nearest, writer.buffered());
    return .unresolved;
}

/// `who` in `go customer(who = .ned)`: a name of the area its `go` found. A `go` that found
/// nothing said so, and one that found no area is a form error (M3.1.5).
fn resolve_setting(context: *Context, reference: Reference, local: u32) Resolution {
    assert(reference.names_count == 1);
    assert(reference.detail < local);
    const tree = context.tree;
    const go = context.resolutions[reference.detail];
    if (go.kind != .declaration) return .unresolved;
    if (tree.declarations[go.index].kind != .area) return .unresolved;
    const namespace = tree.declaration_namespace(go.index);
    if (tree.find(namespace, context.name(reference, 0))) |found| return .of(found, 1);
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // Two names, cut, and a few words fit.
    unit_names.write_quoted(&writer, "", context.text(reference, 0)) catch unreachable;
    writer.writeAll(" is not declared in area ") catch unreachable;
    const area = tree.strings.get(tree.declarations[go.index].name);
    unit_names.write_quoted(&writer, "", area) catch unreachable;
    var nearest: Nearest = .init(context.text(reference, 0));
    if (context.sink.has_room()) {
        story_suggestions.offer_scope(&nearest, tree, namespace, .variable);
    }
    context.report(reference, 0, &nearest, writer.buffered());
    return .unresolved;
}

/// What `name` names as seen from `scope`, a declaration or `none`, in `folder`, or `none`
/// for no folder: the innermost of the scopes around it that has it (spec §3.4.1).
pub fn find_visible(tree: *const Tree, folder: u32, scope: u32, name: StringId) ?Target {
    var declaration = scope;
    var steps: u32 = 0;
    while (declaration != none) : (declaration = tree.declarations[declaration].scope) {
        // A scope comes before what stands in it, so the chain ends.
        assert(steps < tree.declarations.len);
        steps += 1;
        const namespace = tree.declaration_namespace(declaration);
        if (tree.find(namespace, name)) |found| return found;
    }
    var outer = folder;
    steps = 0;
    while (outer != none) : (outer = tree.folders[outer].parent) {
        // A parent comes before its folders, so the chain ends at the root.
        assert(steps < tree.folders.len);
        steps += 1;
        if (tree.find(tree.folder_namespace(outer), name)) |found| return found;
    }
    return null;
}

/// Whether a path ends at `target` and its rest is fields: it holds a value.
pub fn holds_value(tree: *const Tree, target: Target) bool {
    return switch (target.kind) {
        .folder => false,
        .data_file => true,
        .declaration => switch (tree.declarations[target.index].kind) {
            .variable, .parameter, .function => true,
            else => false,
        },
    };
}

/// The names a path steps into after `target`: a folder's, an area's or a character's.
pub fn namespace_inside(tree: *const Tree, target: Target) ?story_tree.Namespace {
    return switch (target.kind) {
        .folder => tree.folder_namespace(target.index),
        .data_file => null,
        .declaration => switch (tree.declarations[target.index].kind) {
            .area, .character => tree.declaration_namespace(target.index),
            else => null,
        },
    };
}

/// What `text`, a path from the story's root, names, a name at a time as script paths
/// step (§3.4): into folders, then areas and characters. Null where a name isn't found, or
/// a step goes into something with no names of its own.
pub fn find_path(tree: *const Tree, text: []const u8) ?Target {
    if (text.len == 0) return null;
    var names = std.mem.splitScalar(u8, text, '.');
    var outer: ?Target = null;
    var steps: u32 = 0;
    while (names.next()) |name| : (steps += 1) {
        // Each name takes a byte at least, so the names end.
        assert(steps <= text.len);
        const namespace = if (outer) |it|
            namespace_inside(tree, it) orelse return null
        else
            tree.folder_namespace(0);
        const id = tree.find_string(name) orelse return null;
        outer = tree.find(namespace, id) orelse return null;
    }
    return outer;
}

/// `folder`, `data file`, or a declaration's kind.
pub fn noun_of(tree: *const Tree, target: Target) []const u8 {
    return switch (target.kind) {
        .folder => "folder",
        .data_file => "data file",
        .declaration => @tagName(tree.declarations[target.index].kind),
    };
}

/// Each declaration, data file and folder whose name a scope around its own has (spec
/// §3.2.1): a level variable called like a root variable, a parameter like a variable.
fn check_shadowing(imported: *const Imported, tree: *const Tree, sink: *Sink) void {
    assert(tree.folders.len >= 1);
    for (tree.declarations, 0..) |declaration, index| {
        if (!is_scoped_name(declaration.kind)) continue;
        const own: Target = .{ .kind = .declaration, .index = @intCast(index) };
        const outer_scope, const outer_folder = if (declaration.scope == none)
            .{ none, tree.folders[declaration.folder].parent }
        else
            .{ tree.declarations[declaration.scope].scope, declaration.folder };
        const namespace = if (declaration.scope == none)
            tree.folder_namespace(declaration.folder)
        else
            tree.declaration_namespace(declaration.scope);
        if (!is_entry(tree, namespace, declaration.name, own)) continue;
        const found = find_visible(tree, outer_folder, outer_scope, declaration.name) orelse
            continue;
        const path = imported.listing.files[declaration.file].path;
        report_shadow(imported, tree, sink, path, declaration.place, declaration.name, found);
    }
    for (tree.data_files, 0..) |data_file, index| {
        const own: Target = .{ .kind = .data_file, .index = @intCast(index) };
        const namespace = tree.folder_namespace(data_file.folder);
        if (!is_entry(tree, namespace, data_file.name, own)) continue;
        const outer = tree.folders[data_file.folder].parent;
        const found = find_visible(tree, outer, none, data_file.name) orelse continue;
        const path = imported.listing.files[data_file.document].path;
        report_shadow(imported, tree, sink, path, null, data_file.name, found);
    }
    for (tree.folders[1..]) |folder| {
        const outer = tree.folders[folder.parent].parent;
        const found = find_visible(tree, outer, none, folder.name) orelse continue;
        report_shadow(imported, tree, sink, folder.path, null, folder.name, found);
    }
}

/// Whether a declaration of `kind` is a name of its folder or of a declaration, which
/// can shadow: not an enum or item, which have their own namespace, or a nameless one.
fn is_scoped_name(kind: DeclarationKind) bool {
    return switch (kind) {
        .@"enum", .item, .actor, .answer => false,
        .variable, .function, .routine, .parameter, .area, .character, .prop => true,
        .cue, .option => true,
    };
}

/// Whether `namespace` finds `own` by `name`: else `own` was a duplicate, reported already.
fn is_entry(tree: *const Tree, namespace: story_tree.Namespace, name: StringId, own: Target) bool {
    const found = tree.find(namespace, name) orelse return false;
    return found.kind == own.kind and found.index == own.index;
}

/// `'x' shadows a variable, at story.krt:3:5`, `… a folder, at market` or `… a data file, at
/// cards.ziggy`.
fn report_shadow(
    imported: *const Imported,
    tree: *const Tree,
    sink: *Sink,
    path: []const u8,
    place: ?Place,
    name: StringId,
    found: Target,
) void {
    assert(path.len > 0);
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // A name and a path, each cut, and a few words fit.
    write_shadow(imported, tree, &writer, name, found) catch unreachable;
    sink.add(path, .shadowed_name, place, writer.buffered());
}

fn write_shadow(
    imported: *const Imported,
    tree: *const Tree,
    writer: *std.Io.Writer,
    name: StringId,
    found: Target,
) std.Io.Writer.Error!void {
    const noun = noun_of(tree, found);
    assert(noun.len > 0);
    try unit_names.write_quoted(writer, "", tree.strings.get(name));
    const article = if (std.mem.indexOfScalar(u8, "aeiou", noun[0]) == null) "a" else "an";
    try writer.print(" shadows {s} {s}, at ", .{ article, noun });
    switch (found.kind) {
        .folder => try story_tree.write_path(writer, tree.folders[found.index].path),
        .data_file => {
            const document = tree.data_files[found.index].document;
            try story_tree.write_path(writer, imported.listing.files[document].path);
        },
        .declaration => {
            const declaration = tree.declarations[found.index];
            try story_tree.write_path(writer, imported.listing.files[declaration.file].path);
            try writer.print(":{d}:{d}", .{ declaration.place.line, declaration.place.column });
        },
    }
}
