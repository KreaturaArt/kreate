//! The grammar units of a story (spec §10.1.7): each value of a data file that some language
//! has data over, `l10n/CODE/PATH.ziggy`, is for the catalogs to translate, by its path in the
//! data. An optional field that the story leaves out is one too, as another language may need
//! it, but a struct, a map or an array that it leaves out has no values to name.
//!
//! What stands in one struct or under one key of a map is a source entry, `table.nouns.lantern`:
//! its fingerprint is that of all its values, so a noun that changed has all its forms to look
//! at again. An array's elements belong to the entry the array stands in.
//!
//! Only the tools run this: it allocates from an arena its caller frees.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const kreate_data = @import("kreate_data");
const grammar_values = @import("grammar_values.zig");
const language_overlays = @import("language_overlays.zig");
const story_cue_table = @import("story_cue_table.zig");
const story_data = @import("story_data.zig");
const story_files = @import("story_files.zig");
const story_linked = @import("story_linked.zig");
const translation_data = @import("translation_data.zig");

const Document = kreate_data.document.Document;
const LineStarts = core.source_place.LineStarts;
const Linked = story_linked.Linked;
const Marker = kreate_data.schema.Marker;
const Place = story_cue_table.Place;
const Schema = kreate_data.schema.Schema;
const Type = kreate_data.schema.Type;
const limits = core.limits;
const none = kreate_data.document.none;
pub const Form = grammar_values.Form;

/// Starts a unit's context in a catalog: no line ID, and no item's path, starts so.
pub const context_prefix = "data.";

pub fn is_context(context: []const u8) bool {
    return std.mem.startsWith(u8, context, context_prefix);
}

/// One step into a document, from its parent's.
pub const Step = struct {
    parent: ?*const Step,
    kind: Kind,
    /// A field's name, or an entry's key with its escapes worked out.
    name: []const u8 = "",
    /// An entry's key as it is written, with its quotes.
    key: []const u8 = "",
    /// An element's place in its array, from 0.
    index: u32 = 0,

    pub const Kind = enum { field, entry, element };
};

pub const Unit = struct {
    data_file: u32,
    /// `data.table.nouns.lantern.article`.
    context: []const u8,
    /// Its place in `Units.entries`.
    entry: u32,
    /// The way to its value; null when the document is the value.
    step: ?*const Step,
    form: Form,
    is_optional: bool,
    /// The story's value, as a catalog has it (grammar_values.zig).
    text: []const u8,
    /// What it may be: `one of masculine, feminine, neuter`.
    about: []const u8,
    /// The writer's, on its field.
    notes: []const []const u8,
};

/// A struct, or a map's entry, with values.
pub const Entry = struct {
    /// `table.nouns.lantern`.
    path: []const u8,
    fingerprint: u32,
    at: Place,
};

pub const Units = struct {
    /// By data file, and in a file as its schema has them.
    list: []const Unit = &.{},
    entries: []const Entry = &.{},

    pub fn fingerprint_of(units: *const Units, unit: *const Unit) u32 {
        return units.entries[unit.entry].fingerprint;
    }
};

pub const Error = Allocator.Error || error{
    /// More than a catalog holds (`too_many_message`).
    TooManyUnits,
};

pub const too_many_message = std.fmt.comptimePrint(
    "the data files that languages have data over have more than {d} values",
    .{limits.translation_units_max},
);

/// The units of the data files of `linked` that one of its languages has data over, among
/// `paths`, the files of the story's folder. One that the catalogs translate has none.
pub fn collect(
    arena: Allocator,
    linked: *const Linked,
    paths: []const []const u8,
) Error!Units {
    var list: std.ArrayList(Unit) = .empty;
    var entries: std.ArrayList(Entry) = .empty;
    for (linked.tree.data_files, linked.documents.reads, 0..) |data_file, *maybe_read, index| {
        // The data of a story that linked read.
        const read = &maybe_read.*.?;
        const path = linked.files[data_file.document].path;
        if (!is_overlaid(linked, path, paths) or language_overlays.has_texts(&read.schema)) {
            continue;
        }
        const source = read.document.source;
        var walk: Walk = .{
            .arena = arena,
            .read = read,
            .file = data_file.document,
            .data_file = @intCast(index),
            .line_starts = .init(source, try arena.alloc(u32, source.len + 1)),
            .list = &list,
        };
        const owner = try translation_data.owner_of(arena, &linked.tree, @intCast(index));
        const first = entries.items.len;
        try walk.run(owner);
        for (walk.owners.items) |*own| {
            try entries.append(arena, .{
                .path = own.path,
                .fingerprint = @truncate(own.hasher.final()),
                .at = own.at,
            });
        }
        for (list.items[walk.first_unit..]) |*unit| unit.entry += @intCast(first);
    }
    assert(entries.items.len <= list.items.len);
    return .{ .list = list.items, .entries = entries.items };
}

/// Whether one of `paths` stands over the data file at `path`, for a language of `linked`.
fn is_overlaid(linked: *const Linked, path: []const u8, paths: []const []const u8) bool {
    if (linked.languages.len < 2) return false;
    for (paths) |other| {
        for (linked.languages[1..]) |*code| {
            const own = story_files.overlaid_by(other, code.text()) orelse continue;
            if (std.mem.eql(u8, own, path)) return true;
        }
    }
    return false;
}

/// What is left to walk, the next of its kind first.
const Frame = struct {
    kind: Kind,
    /// The value, or `none` for a field that is left out; of `fields` the struct; of
    /// `children` the entry or the element.
    node: u32,
    /// The value's type, or that of each child; of `fields` the struct's declaration.
    type: u32,
    /// The next field's place in the declaration, or the element's in its array.
    next: u32 = 0,
    step: ?*const Step,
    path: []const u8,
    /// Its place in `Walk.owners` once it has a value, by its path.
    owner: []const u8,
    /// Where the owner starts.
    owner_node: u32,
    in_array: bool = false,
    marker: Marker = .{},
    doc: kreate_data.schema.Doc = .{},

    const Kind = enum { value, fields, entries, elements };
};

const Walk = struct {
    arena: Allocator,
    read: *const story_data.Read,
    file: u32,
    data_file: u32,
    line_starts: LineStarts,
    list: *std.ArrayList(Unit),
    first_unit: u32 = 0,
    owners: std.ArrayList(Owner) = .empty,
    owner_places: std.StringHashMapUnmanaged(u32) = .empty,
    /// A level of nesting leaves one frame behind, and has one of its own.
    stack: core.BoundedStack(Frame, limits.data_nesting_max + 2) = .{},

    const Owner = struct { path: []const u8, hasher: std.hash.Wyhash, at: Place };

    fn run(walk: *Walk, path: []const u8) Error!void {
        assert(walk.stack.is_empty());
        walk.first_unit = @intCast(walk.list.items.len);
        const schema = &walk.read.schema;
        walk.push(.{
            .kind = .value,
            .node = Document.root,
            .type = schema.root_type,
            .step = null,
            .path = path,
            .owner = path,
            .owner_node = Document.root,
            .marker = schema.root_marker,
            .doc = schema.root_doc,
        });
        // A frame is a node of the document, or a field that a struct of it leaves out.
        const frames_max = 2 * walk.read.document.nodes.len * (schema.members.len + 1);
        var frames: usize = 0;
        while (walk.stack.pop()) |frame| : (frames += 1) {
            assert(frames <= frames_max);
            switch (frame.kind) {
                .value => try walk.visit(&frame),
                .fields => try walk.visit_field(&frame),
                .entries, .elements => try walk.visit_child(&frame),
            }
        }
    }

    fn push(walk: *Walk, frame: Frame) void {
        // The parser allows no deeper nesting than the stack holds.
        walk.stack.push(frame) catch unreachable;
    }

    fn visit(walk: *Walk, frame: *const Frame) Error!void {
        const document = &walk.read.document;
        const expected = &walk.read.schema.types[frame.type];
        const has_value = frame.node != none and document.node(frame.node).tag != .null;
        if (walk.form_of(expected, frame)) |form| return walk.add(frame, expected, form);
        if (!has_value) return;
        const found = document.node(frame.node);
        var inside = frame.*;
        inside.next = 0;
        switch (found.tag) {
            .@"struct" => {
                // An `any` holds what it likes, and none of it has a type.
                if (expected.tag != .named) return;
                inside.kind = .fields;
                inside.type = expected.child;
                // The struct of an entry is the entry's.
                if (!frame.in_array and !std.mem.eql(u8, frame.owner, frame.path)) {
                    inside.owner = frame.path;
                    inside.owner_node = frame.node;
                }
            },
            .map, .array => {
                if (expected.tag != .map and expected.tag != .slice) return;
                inside.kind = if (found.tag == .map) .entries else .elements;
                inside.in_array = frame.in_array or found.tag == .array;
                inside.node = found.first_child;
                inside.type = expected.child;
                if (inside.node == none) return;
            },
            else => return,
        }
        walk.push(inside);
    }

    /// How a catalog has a value of the type `expected`, or null for one that holds others.
    fn form_of(walk: *const Walk, expected: *const Type, frame: *const Frame) ?Form {
        return switch (expected.tag) {
            .bytes => .text,
            .int, .float, .bool => .value,
            .slice, .map => null,
            .named => switch (walk.read.schema.declarations[expected.child].kind) {
                .@"struct" => null,
                .@"union" => .name,
            },
            .any => {
                if (frame.marker.kind == .item) return .name;
                if (frame.node == none) return null;
                return switch (walk.read.document.node(frame.node).tag) {
                    .string, .string_escaped, .string_lines => .text,
                    .@"enum", .@"union" => .name,
                    .integer, .float, .true, .false => .value,
                    .@"struct", .map, .array, .field, .entry, .null => null,
                };
            },
        };
    }

    fn visit_field(walk: *Walk, frame: *const Frame) Error!void {
        const schema = &walk.read.schema;
        const members = schema.members_of(frame.type);
        if (frame.next == members.len) return;
        var following = frame.*;
        following.next += 1;
        walk.push(following);
        const member = &members[frame.next];
        const name = schema.source[member.name_start..member.name_end];
        const step = try walk.arena.create(Step);
        step.* = .{ .parent = frame.step, .kind = .field, .name = name };
        var value = frame.*;
        value.kind = .value;
        value.node = walk.read.document.find_field(frame.node, name);
        value.type = member.type;
        value.step = step;
        value.path = try translation_data.path_in(walk.arena, frame.path, name);
        value.marker = member.marker;
        value.doc = member.doc;
        walk.push(value);
    }

    fn visit_child(walk: *Walk, frame: *const Frame) Error!void {
        const arena = walk.arena;
        const document = &walk.read.document;
        var following = frame.*;
        following.next += 1;
        following.node = document.node(frame.node).next_sibling;
        if (following.node != none) walk.push(following);
        const step = try arena.create(Step);
        var value = frame.*;
        value.kind = .value;
        value.step = step;
        if (frame.kind == .elements) {
            step.* = .{ .parent = frame.step, .kind = .element, .index = frame.next };
            value.path = try std.fmt.allocPrint(arena, "{s}[{d}]", .{ frame.path, frame.next });
            return walk.push(value);
        }
        const key = document.text(frame.node);
        const name = kreate_data.values.decode_string(
            .string_escaped,
            key,
            // A decoded string is no longer than it is written.
            try arena.alloc(u8, key.len),
        ) catch unreachable;
        step.* = .{ .parent = frame.step, .kind = .entry, .name = name, .key = key };
        value.path = try translation_data.path_in(arena, frame.path, name);
        value.node = document.value(frame.node);
        if (!frame.in_array) value.owner = value.path;
        if (!frame.in_array) value.owner_node = frame.node;
        walk.push(value);
    }

    fn add(walk: *Walk, frame: *const Frame, expected: *const Type, form: Form) Error!void {
        const arena = walk.arena;
        if (walk.list.items.len == limits.translation_units_max) return error.TooManyUnits;
        const document = &walk.read.document;
        const text = if (frame.node == none)
            grammar_values.null_text
        else
            try grammar_values.text_of(arena, document, frame.node, form);
        const owner = try walk.owner_of(frame);
        // One that the story leaves out, as a new field of a schema, changes no entry.
        if (frame.node != none and document.node(frame.node).tag != .null) {
            const hasher = &walk.owners.items[owner].hasher;
            hasher.update(frame.path);
            hasher.update(&.{0});
            hasher.update(text);
            hasher.update(&.{0});
        }
        try walk.list.append(arena, .{
            .data_file = walk.data_file,
            .context = try std.mem.concat(arena, u8, &.{ context_prefix, frame.path }),
            .entry = owner,
            .step = frame.step,
            .form = form,
            .is_optional = expected.optional,
            .text = text,
            .about = try walk.about_of(frame, expected, form),
            .notes = try translation_data.notes_of(arena, &walk.read.schema, frame.doc),
        });
    }

    fn owner_of(walk: *Walk, frame: *const Frame) Allocator.Error!u32 {
        const slot = try walk.owner_places.getOrPut(walk.arena, frame.owner);
        if (!slot.found_existing) {
            slot.value_ptr.* = @intCast(walk.owners.items.len);
            const place = walk.line_starts.place(walk.read.document.node(frame.owner_node).start);
            try walk.owners.append(walk.arena, .{
                .path = frame.owner,
                .hasher = .init(0),
                .at = .{ .file = walk.file, .line = place.line, .column = place.column },
            });
        }
        assert(slot.value_ptr.* < walk.owners.items.len);
        return slot.value_ptr.*;
    }

    /// What the value may be, for a translator.
    fn about_of(
        walk: *const Walk,
        frame: *const Frame,
        expected: *const Type,
        form: Form,
    ) Allocator.Error![]const u8 {
        const schema = &walk.read.schema;
        var about: std.ArrayList(u8) = .empty;
        const arena = walk.arena;
        switch (form) {
            .text => try about.appendSlice(arena, "a text"),
            .value => try about.appendSlice(arena, switch (expected.tag) {
                .int => "a whole number",
                .float => "a number",
                .bool => "true or false",
                else => "a number, true or false",
            }),
            .name => if (expected.tag == .named) {
                for (schema.members_of(expected.child), 0..) |*member, index| {
                    try about.appendSlice(arena, if (index == 0) "one of " else ", ");
                    const name = schema.source[member.name_start..member.name_end];
                    try about.appendSlice(arena, name);
                }
            } else if (frame.marker.kind == .item) {
                try about.appendSlice(arena, "an item of ");
                try about.appendSlice(arena, frame.marker.name);
            } else {
                try about.appendSlice(arena, "a name");
            },
        }
        if (expected.optional) try about.appendSlice(arena, "; null for none");
        assert(about.items.len > 0);
        return about.items;
    }
};
