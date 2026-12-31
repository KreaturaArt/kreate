//! What may stand in a text template of a document (spec §3.6.11): after a `{` the slots and
//! the forms, and what a form or a slot takes. The link's own reader of a template says which
//! of them the code before the cursor waits for (`text_template.wanted_in`).

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const core = @import("core");
const kreate_data = @import("kreate_data");
const candidates_module = @import("candidates.zig");
const completions = @import("completions.zig");
const cursor_module = @import("cursor.zig");
const cursor_in_data = @import("cursor_in_data.zig");
const ranges = @import("ranges.zig");

const text_template = compiler.text_template;
const Allocator = std.mem.Allocator;
const Candidates = candidates_module.Candidates;
const MarkerKind = kreate_data.schema.MarkerKind;
const Offer = completions.Offer;
const Place = completions.Place;
const Slots = text_template.Slots;
const Target = compiler.story_tree.Target;
const TypeTag = kreate_data.schema.TypeTag;
const Wanted = text_template.Wanted;

const none = kreate_data.schema.none;

/// The forms of a template, as they are written after a `{`.
const forms = [_][]const u8{ "@em", "@field", "@plural", "@plural_of", "@style" };

/// What may stand at `place`, in a text at `cursor` that is a template by its schema, the file
/// `schema_file` of the story.
pub fn find_in_text(
    place: *const Place,
    cursor: *const cursor_in_data.Cursor,
    schema_file: u32,
) Allocator.Error!?Offer {
    assert(cursor.slot.marker.kind == .template and cursor.slot.marker.slots != none);
    const story = place.story orelse return null;
    const linking = story.linking;
    const data_file: u32 = for (linking.tree.data_files, 0..) |data_file, index| {
        if (data_file.schema == schema_file) break @intCast(index);
    } else return null;
    // The link reads the document by that schema, or says why it can't.
    if (linking.documents.reads[data_file] == null) return null;
    const slots: Slots = .{
        .tree = &linking.tree,
        .documents = &linking.documents,
        .data_file = data_file,
        .declaration = cursor.slot.marker.slots,
    };
    const before = try line_before(place, cursor.written) orelse return null;
    const word = word_at_end(before);
    const start = word.path_start orelse word.start;
    const line = try place.arena.create(text_template.Line);
    const head = cursor_module.head_start(line.copy(before), 0, 1 + start) orelse return null;
    const wanted = text_template.wanted_in(&slots, line, head, 1 + start);
    var candidates: Candidates = .{ .story = story, .names = .none };
    const typed = before[word.start..];
    const may_be_form = typed.len == 0 or typed[0] == '@';
    if (wanted == .head and word.path_start == null and may_be_form) try add_forms(&candidates);
    if (word.path_start != null) {
        try add_after_dot(&candidates, &slots, wanted, before[start .. word.start - 1]);
    } else if (typed.len == 0 or typed[0] != '@') {
        try add_wanted(&candidates, &slots, wanted, typed.len == 0);
    }
    var end = place.offset;
    while (end < place.text.len and ranges.is_word_byte(place.text[end])) end += 1;
    // A name has no escapes, so it is as long in the file.
    const word_start: u32 = @intCast(place.offset - typed.len);
    return .{
        .word = .{ .start = word_start, .end = end },
        .typed = typed,
        .candidates = candidates.list.items,
    };
}

/// The template's line up to the cursor, its escapes worked out, or null in an escape.
fn line_before(place: *const Place, written: cursor_in_data.Written) Allocator.Error!?[]const u8 {
    switch (written) {
        .nothing, .name, .word => return null,
        .line => |line| {
            const before = place.text[line.start..place.offset];
            return if (before.len <= core.limits.text_value_bytes_max) before else null;
        },
        .string => |string| {
            const text = place.text[string.start..place.offset];
            const quoted = try std.mem.concat(place.arena, u8, &.{ "\"", text, "\"" });
            var tokenizer: kreate_data.tokenizer.Tokenizer = .init(quoted);
            const token = tokenizer.next();
            const is_string = token.tag == .string or token.tag == .string_escaped;
            if (!is_string or token.end != quoted.len) return null;
            const buffer = try place.arena.alloc(u8, core.limits.text_value_bytes_max);
            const decode = kreate_data.values.decode_string;
            const decoded = decode(.string_escaped, quoted, buffer) catch return null;
            const newline = std.mem.findScalarLast(u8, decoded, '\n') orelse return decoded;
            return decoded[newline + 1 ..];
        },
    }
}

const Word = struct {
    /// Where it starts, with the `@` before it.
    start: u32,
    /// Where the name before its `.` starts, which may be empty, as an item's is.
    path_start: ?u32 = null,
};

fn word_at_end(text: []const u8) Word {
    var start: u32 = @intCast(text.len);
    while (start > 0 and ranges.is_word_byte(text[start - 1])) start -= 1;
    if (start == 0) return .{ .start = 0 };
    switch (text[start - 1]) {
        '@' => return .{ .start = start - 1 },
        '.' => {
            var path_start = start - 1;
            while (path_start > 0 and is_path_byte(text[path_start - 1])) path_start -= 1;
            return .{ .start = start, .path_start = path_start };
        },
        else => return .{ .start = start },
    }
}

fn is_path_byte(byte: u8) bool {
    return byte == '.' or ranges.is_word_byte(byte);
}

fn add_forms(candidates: *Candidates) Allocator.Error!void {
    for (forms) |form| {
        const detail = "built-in";
        const rank = .builtin;
        try candidates.add(.{ .label = form, .kind = .Function, .detail = detail, .rank = rank });
    }
}

fn add_wanted(
    candidates: *Candidates,
    slots: *const Slots,
    wanted: Wanted,
    is_new: bool,
) Allocator.Error!void {
    switch (wanted) {
        .none => {},
        .head => {
            for (std.enums.values(TypeTag)) |tag| {
                if (tag != .any) try add_slots(candidates, slots, tag, .none);
            }
            try add_slots(candidates, slots, .any, .text);
            try candidates.add(.{ .label = "if", .kind = .Keyword, .rank = .word });
        },
        .truth => |truth| {
            try add_slots(candidates, slots, .bool, .none);
            if (truth.is_negated) return;
            try candidates.add(.{ .label = "not", .kind = .Keyword, .rank = .word });
        },
        .number => try add_slots(candidates, slots, .int, .none),
        .counted => try add_slots(candidates, slots, .any, .plural),
        .item => try add_slots(candidates, slots, .any, .item),
        .table => try add_tables(candidates, slots, null),
        .style => if (is_new) try add_styles(candidates, "."),
    }
}

/// Adds the data files that a `@field` can look an item up in, and the folders that lead to
/// one: those seen from the template's file, or those in `outer`.
fn add_tables(
    candidates: *Candidates,
    slots: *const Slots,
    outer: ?Target,
) Allocator.Error!void {
    const tree = slots.tree;
    const is_table = try candidates.story.arena.alloc(bool, tree.data_files.len);
    for (is_table, slots.documents.reads, 0..) |*own, read, index| {
        own.* = read != null and slots.row_of(@intCast(index)) != null;
    }
    for (tree.data_files, is_table, 0..) |data_file, is_own, index| {
        const target: Target = .{ .kind = .data_file, .index = @intCast(index) };
        const name = tree.strings.get(data_file.name);
        if (!is_own or !std.meta.eql(slots.step_path(outer, name), target)) continue;
        try candidates.add(.{
            .label = name,
            .kind = .File,
            .detail = "data file",
            .rank = .folder,
            .meaning = .{ .data_file = target.index },
        });
    }
    for (tree.folders[1..], 1..) |folder, index| {
        const target: Target = .{ .kind = .folder, .index = @intCast(index) };
        const name = tree.strings.get(folder.name);
        if (!std.meta.eql(slots.step_path(outer, name), target)) continue;
        const leads_on = for (tree.data_files, is_table) |data_file, is_own| {
            if (is_own and is_within(tree, data_file.folder, target.index)) break true;
        } else false;
        if (!leads_on) continue;
        try candidates.add(.{
            .label = name,
            .kind = .Folder,
            .detail = "folder",
            .rank = .outer_folder,
            .meaning = .{ .folder = target.index },
        });
    }
}

fn is_within(tree: *const compiler.story_tree.Tree, folder: u32, outer: u32) bool {
    var current = folder;
    for (0..tree.folders.len) |_| {
        if (current == outer) return true;
        current = tree.folders[current].parent;
        if (current == compiler.story_tree.none) return false;
    }
    unreachable;
}

/// Adds what may stand after `name` and a `.`: a field of a slot's item, or an item.
fn add_after_dot(
    candidates: *Candidates,
    slots: *const Slots,
    wanted: Wanted,
    name: []const u8,
) Allocator.Error!void {
    const kind: MarkerKind = switch (wanted) {
        .head => .text,
        .counted => .plural,
        .style => return if (name.len == 0) add_styles(candidates, ""),
        .table => {
            var outer: ?Target = null;
            var steps = std.mem.splitScalar(u8, name, '.');
            while (steps.next()) |step| outer = slots.step_path(outer, step) orelse return;
            return add_tables(candidates, slots, outer);
        },
        .none, .truth, .number, .item => return,
    };
    const slot = slots.find(name) orelse return;
    if (slots.tag_of(slot) != .any) return;
    const map = slots.map_of(slot) orelse return;
    const schema = &slots.documents.reads[map.data_file].?.schema;
    const entry = struct_of(slots, slot) orelse return;
    const first = schema.declarations[entry].first_member;
    for (schema.members_of(entry), first..) |member, position| {
        if (member.marker.kind != kind) continue;
        const index: u32 = @intCast(position);
        try candidates.add(.{
            .label = schema.member_name(index),
            .kind = .Field,
            .detail = schema.type_text(member.type),
            .rank = .inside,
            .meaning = .{ .member = .{
                .file = slots.tree.data_files[map.data_file].schema,
                .index = index,
            } },
        });
    }
}

/// The struct that the entries of an item slot's map are, or null for one without fields.
fn struct_of(slots: *const Slots, slot: u32) ?u32 {
    const map = slots.map_of(slot) orelse return null;
    const schema = &slots.documents.reads[map.data_file].?.schema;
    const entry = schema.types[map.entry_type];
    if (entry.tag != .named or schema.declarations[entry.child].kind != .@"struct") return null;
    return entry.child;
}

/// Adds the slots of a type; of items, those whose entries have a field marked `kind`, or all
/// for `item`.
fn add_slots(
    candidates: *Candidates,
    slots: *const Slots,
    tag: TypeTag,
    kind: MarkerKind,
) Allocator.Error!void {
    assert((tag == .any) == (kind != .none));
    const schema = slots.schema();
    const first = schema.declarations[slots.declaration].first_member;
    for (schema.members_of(slots.declaration), first..) |member, position| {
        const slot: u32 = @intCast(position);
        if (slots.tag_of(slot) != tag) continue;
        if (tag == .any and kind != .item and !has_field(slots, slot, kind)) continue;
        try candidates.add(.{
            .label = schema.member_name(slot),
            .kind = .Variable,
            .detail = if (tag == .any) member.marker.name else schema.type_text(member.type),
            .rank = .inside,
            .meaning = .{ .member = .{
                .file = slots.tree.data_files[slots.data_file].schema,
                .index = slot,
            } },
        });
    }
}

fn has_field(slots: *const Slots, slot: u32, kind: MarkerKind) bool {
    const map = slots.map_of(slot) orelse return false;
    const entry = struct_of(slots, slot) orelse return false;
    const schema = &slots.documents.reads[map.data_file].?.schema;
    for (schema.members_of(entry)) |member| if (member.marker.kind == kind) return true;
    return false;
}

/// Adds the story's items, any of which is a style.
fn add_styles(candidates: *Candidates, prefix: []const u8) Allocator.Error!void {
    const tree = &candidates.story.linking.tree;
    for (tree.declarations, 0..) |declaration, index| {
        if (declaration.kind != .@"enum") continue;
        try candidates.add_items(prefix, @intCast(index));
    }
}
