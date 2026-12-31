//! The translation units of a story's data (translation_units.zig, spec §3.6.7, §10.1.9): each
//! field marked `kreate: text`, `plural` or `template` of the data files, and of the tool files,
//! whose schemas may add such fields of the game's own (§3.7). A unit's owner is the struct or
//! the map entry that holds the field, `cards.moth`. An array's elements have no names, and
//! would not keep their places, so their texts belong to the array, as an unnamed option's
//! lines belong to its cue.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const limits = core.limits;
const kreate_data = @import("kreate_data");
const memory_carver = @import("memory_carver.zig");
const story_data = @import("story_data.zig");
const story_files = @import("story_files.zig");
const story_linked = @import("story_linked.zig");
const story_templates = @import("story_templates.zig");
const story_tree = @import("story_tree.zig");
const unit_strings = @import("unit_strings.zig");
const translation_units = @import("translation_units.zig");

const document_module = kreate_data.document;
const schema_module = kreate_data.schema;
const values = kreate_data.values;
const Document = document_module.Document;
const Schema = schema_module.Schema;
const Carver = memory_carver.Carver;
const File = story_files.File;
const Linked = story_linked.Linked;
const LineStarts = core.source_place.LineStarts;
const Slot = translation_units.Slot;
const Unit = translation_units.Unit;
const none = translation_units.none;
const alignment = std.mem.Alignment.fromByteUnits(memory_carver.alignment_max);

/// The manifest's field that limits every option title (spec §3.7.1).
const option_length_field = "option_length_max";

/// Adds each unit of the data files and the tool files of `linked` to `list`. Gives the
/// manifest's `option_length_max`, or 0.
pub fn collect(
    arena: Allocator,
    files: []const File,
    linked: *const Linked,
    list: *std.ArrayList(Unit),
) Allocator.Error!u32 {
    const tree = &linked.tree;
    for (tree.data_files, linked.documents.reads, 0..) |data_file, *read, index| {
        // The data of a story that linked read.
        const dotted = try owner_of(arena, tree, @intCast(index));
        const first = list.items.len;
        try add_document(arena, &read.*.?, data_file.document, dotted, list);
        for (list.items[first..]) |*unit| unit.data_file = @intCast(index);
    }
    var option_length_max: u32 = 0;
    for (story_templates.all) |template| {
        const document = story_data.find_file(files, template.path) orelse continue;
        const read = try read_tool(arena, files, document);
        const owner = template.path[0 .. template.path.len - ".ziggy".len];
        const first = list.items.len;
        try add_document(arena, &read, document, owner, list);
        for (list.items[first..]) |*unit| unit.node = none;
        if (std.mem.eql(u8, template.path, story_templates.manifest.path)) {
            option_length_max = option_length(&read.document);
        }
    }
    return option_length_max;
}

/// The path of data file `data_file`, which owns what stands at its root: `table.nouns`.
pub fn owner_of(
    arena: Allocator,
    tree: *const story_tree.Tree,
    data_file: u32,
) Allocator.Error![]const u8 {
    const own = &tree.data_files[data_file];
    const folder = tree.folders[own.folder];
    const name = tree.strings.get(own.name);
    assert(name.len > 0);
    if (folder.parent == none) return arena.dupe(u8, name);
    const owner = try std.fmt.allocPrint(arena, "{s}.{s}", .{ folder.path, name });
    // A folder's path has its files' slashes.
    std.mem.replaceScalar(u8, owner, '/', '.');
    return owner;
}

/// The tool file at `document`, which the link read before.
fn read_tool(
    arena: Allocator,
    files: []const File,
    document: u32,
) Allocator.Error!story_data.Read {
    const path = try std.fmt.allocPrint(arena, "{s}-schema", .{files[document].path});
    const schema = story_data.find_file(files, path).?;
    const bytes = @max(files[document].bytes.len, files[schema].bytes.len);
    var carver: Carver = .counting_only;
    _ = story_data.Buffers.carve(&carver, @intCast(bytes));
    carver = .init(try arena.alignedAlloc(u8, alignment, @intCast(carver.used)));
    const data_file: story_tree.DataFile = .{
        .name = unit_strings.empty,
        .folder = 0,
        .document = document,
        .schema = schema,
    };
    var diagnostic: kreate_data.Diagnostic = .{};
    var failed: u32 = none;
    const buffers: story_data.Buffers = .carve(&carver, @intCast(bytes));
    return story_data.read_file(files, data_file, buffers, &diagnostic, &failed) catch unreachable;
}

fn option_length(document: *const Document) u32 {
    const value = document.find_field(Document.root, option_length_field);
    if (value == document_module.none or document.node(value).tag != .integer) return 0;
    // The link checked every title against it: none is longer than its line.
    return std.math.cast(u32, values.parse_integer(document.text(value)).?) orelse 0;
}

/// A value of a document, with what its schema says of it.
const Frame = struct {
    node: u32,
    /// The value's type; for a struct's field, the struct's declaration instead.
    type: u32,
    /// The path of the struct, map or array that the node is or stands in.
    owner: []const u8,
    /// Somewhere in an array: `owner` stays the array's.
    in_array: bool = false,
    /// The node's next sibling is read by the same rule.
    siblings: bool = false,
};

/// Two frames per level of nesting: a node's next sibling and its first child.
const stack_capacity = 2 * limits.data_nesting_max + 2;

const Walk = struct {
    arena: Allocator,
    document: *const Document,
    schema: *const Schema,
    file: u32,
    line_starts: LineStarts,
    list: *std.ArrayList(Unit),
    stack: core.BoundedStack(Frame, stack_capacity) = .{},

    fn push(walk: *Walk, frame: Frame) void {
        assert(frame.node < walk.document.nodes.len);
        // The parser allows no deeper nesting than the stack holds.
        walk.stack.push(frame) catch unreachable;
    }

    fn visit(walk: *Walk, frame: Frame) Allocator.Error!void {
        const document = walk.document;
        const schema = walk.schema;
        const found = document.node(frame.node);
        if (found.tag == .field) return walk.visit_field(frame);
        if (found.tag == .entry) {
            const buffer = try walk.arena.alloc(u8, document.text(frame.node).len);
            const key = values.decode_string(.string_escaped, document.text(frame.node), buffer);
            const owner = try walk.join(frame, key catch unreachable);
            return walk.push(.{
                .node = document.value(frame.node),
                .type = frame.type,
                .owner = owner,
                .in_array = frame.in_array,
            });
        }
        const expected = schema.types[frame.type];
        var children: Frame = .{
            .node = found.first_child,
            .type = expected.child,
            .owner = frame.owner,
            .in_array = frame.in_array or found.tag == .array,
            .siblings = found.tag != .@"union",
        };
        switch (found.tag) {
            .array, .map => assert(expected.tag == .slice or expected.tag == .map),
            .@"struct" => {
                // An `any` holds what it likes, and none of it is marked.
                if (expected.tag != .named) return;
            },
            .@"union" => {
                if (expected.tag != .named) return;
                const member = schema.find_member(expected.child, document.name(frame.node)).?;
                children.type = schema.members[member].type;
            },
            else => return,
        }
        if (children.node != document_module.none) walk.push(children);
    }

    /// The path of `name` in `frame`'s owner, or in an array the array's own.
    fn join(walk: *Walk, frame: Frame, name: []const u8) Allocator.Error![]const u8 {
        return if (frame.in_array) frame.owner else path_in(walk.arena, frame.owner, name);
    }

    fn visit_field(walk: *Walk, frame: Frame) Allocator.Error!void {
        const document = walk.document;
        const name = document.name(frame.node);
        const value = document.value(frame.node);
        const member = walk.schema.members[walk.schema.find_member(frame.type, name).?];
        const tag = document.node(value).tag;
        switch (member.marker.kind) {
            .text, .template => if (tag != .null) {
                const forms = try walk.arena.alloc([]const u8, 1);
                forms[0] = try walk.text_of(value);
                if (forms[0].len == 0) return;
                if (member.marker.kind == .text) {
                    return walk.add_unit(frame, value, member, .data, forms);
                }
                try walk.add_unit(frame, value, member, .template, forms);
                const unit = &walk.list.items[walk.list.items.len - 1];
                unit.slots_declaration = member.marker.slots;
                unit.slots = try slots_of(walk.arena, walk.schema, member.marker.slots);
            },
            .plural => if (tag != .null) {
                // The link found as many as the source language has.
                assert(document.node(value).child_count > 0);
                const forms = try walk.arena.alloc([]const u8, document.node(value).child_count);
                var child = document.node(value).first_child;
                for (forms) |*form| {
                    form.* = try walk.text_of(child);
                    child = document.node(child).next_sibling;
                }
                assert(child == document_module.none);
                try walk.add_unit(frame, value, member, .plural, forms);
            },
            else => walk.push(.{
                .node = value,
                .type = member.type,
                .owner = try walk.join(frame, name),
                .in_array = frame.in_array,
            }),
        }
    }

    fn text_of(walk: *Walk, node: u32) Allocator.Error![]const u8 {
        const written = walk.document.text(node);
        const buffer = try walk.arena.alloc(u8, written.len);
        // A decoded string is no longer than it is written.
        return values.decode_string(walk.document.node(node).tag, written, buffer) catch
            unreachable;
    }

    fn add_unit(
        walk: *Walk,
        frame: Frame,
        value: u32,
        member: schema_module.Member,
        kind: translation_units.Kind,
        forms: []const []const u8,
    ) Allocator.Error!void {
        const place = walk.line_starts.place(walk.document.node(value).start);
        try walk.list.append(walk.arena, .{
            .owner = frame.owner,
            .kind = kind,
            .field = walk.schema.source[member.name_start..member.name_end],
            .forms = forms,
            .fingerprint = translation_units.fingerprint_of(forms),
            .at = .{ .file = walk.file, .line = place.line, .column = place.column },
            .node = value,
            .marker = member.marker.start,
            .notes = try notes_of(walk.arena, walk.schema, member.doc),
            .length_max = member.marker.limit,
        });
    }
};

/// The slots that the struct `declaration` gives a text template.
fn slots_of(
    arena: Allocator,
    schema: *const Schema,
    declaration: u32,
) Allocator.Error![]const Slot {
    assert(schema.declarations[declaration].holds_slots);
    const members = schema.members_of(declaration);
    const slots = try arena.alloc(Slot, members.len);
    for (slots, members) |*slot, member| {
        const found = schema.types[member.type];
        slot.* = .{
            .name = schema.source[member.name_start..member.name_end],
            .type = switch (found.tag) {
                .any => try std.fmt.allocPrint(arena, "item of {s}", .{member.marker.name}),
                .bool, .int, .float, .bytes => |tag| try std.fmt.allocPrint(arena, "{s}{t}", .{
                    if (found.optional) "?" else "", tag,
                }),
                .slice, .map, .named => unreachable,
            },
            .notes = try notes_of(arena, schema, member.doc),
        };
    }
    return slots;
}

/// The path of `name` in `owner`.
pub fn path_in(arena: Allocator, owner: []const u8, name: []const u8) Allocator.Error![]const u8 {
    assert(owner.len > 0);
    const is_plain = for (name, 0..) |byte, index| {
        const is_letter = std.ascii.isAlphabetic(byte) or byte == '_';
        if (!is_letter and (index == 0 or !std.ascii.isDigit(byte))) break false;
    } else name.len > 0;
    if (is_plain) return std.fmt.allocPrint(arena, "{s}.{s}", .{ owner, name });
    return std.fmt.allocPrint(arena, "{s}.@\"{f}\"", .{ owner, std.zig.fmtString(name) });
}

/// Adds the units of the document `read`, the story's file `file`, whose root is `owner`.
fn add_document(
    arena: Allocator,
    read: *const story_data.Read,
    file: u32,
    owner: []const u8,
    list: *std.ArrayList(Unit),
) Allocator.Error!void {
    assert(owner.len > 0);
    const source = read.document.source;
    var walk: Walk = .{
        .arena = arena,
        .document = &read.document,
        .schema = &read.schema,
        .file = file,
        .line_starts = .init(source, try arena.alloc(u32, source.len + 1)),
        .list = list,
    };
    walk.push(.{ .node = Document.root, .type = read.schema.root_type, .owner = owner });
    var steps: u32 = 0;
    while (walk.stack.pop()) |frame| : (steps += 1) {
        assert(steps <= read.document.nodes.len);
        const found = read.document.node(frame.node);
        if (frame.siblings and found.next_sibling != document_module.none) {
            var next = frame;
            next.node = found.next_sibling;
            walk.push(next);
        }
        try walk.visit(frame);
    }
}

/// The lines of a doc comment, its marker left out (spec §3.6.3): a unit's notes.
pub fn notes_of(
    arena: Allocator,
    schema: *const Schema,
    doc: schema_module.Doc,
) Allocator.Error![]const []const u8 {
    assert(doc.start <= doc.end);
    if (doc.start == doc.end) return &.{};
    var notes: std.ArrayList([]const u8) = .empty;
    var lines = std.mem.splitScalar(u8, schema.source[doc.start..doc.end], '\n');
    while (lines.next()) |line| {
        const text = std.mem.trimStart(u8, line, " \t");
        assert(std.mem.startsWith(u8, text, "///"));
        try notes.append(arena, std.mem.trim(u8, text["///".len..], " \r"));
    }
    return notes.items;
}
