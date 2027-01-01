//! The story's Ziggy files, read with kreate_data, as far as names go (spec §3.6): each data
//! file is a name of its folder, and data declares enums and items. A union marked
//! `kreate: enum` is an enum whose cases are its items, in any schema that has one: a data
//! file's or an enum schema, which has no document. The same union in several schemas is one
//! enum, if its cases are the same. A map marked `kreate: enum NAME` declares the enum `NAME`,
//! its keys the items.
//!
//! Each document is checked against its schema, and once every enum is known, each value
//! marked `kreate: item NAME` against `NAME`. A file breaks one rule at most: kreate_data
//! stops at the first. The tool files (§3.7) are M3.2's.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const kreate_data = @import("kreate_data");
const memory_carver = @import("memory_carver.zig");
const story_files = @import("story_files.zig");
const story_tree = @import("story_tree.zig");
const story_diagnostics = @import("story_diagnostics.zig");
const story_suggestions = @import("story_suggestions.zig");
const unit_names = @import("unit_names.zig");

const schema_module = kreate_data.schema;
const document_module = kreate_data.document;
const Nearest = core.nearest.Nearest;
const State = story_tree.State;
const File = story_files.File;
const Place = story_diagnostics.Place;
const none = story_tree.none;

/// The tool files' schemas at a story's root, which are no data's and no enum schemas.
const tool_schemas = [_][]const u8{
    "story.ziggy-schema",
    "cast.ziggy-schema",
    "snippets.ziggy-schema",
    "tags.ziggy-schema",
};

/// The buffers that read one Ziggy file, the longest the story has.
pub const Buffers = struct {
    schema: schema_module.Buffers,
    nodes: []document_module.Node,
    items: []kreate_data.StoryName,

    /// For a file of `bytes` bytes: at least twice what the densest inputs need, a node for
    /// each byte (`[1,1]` needs one for each two) and a schema member for each two.
    pub fn carve(carver: *memory_carver.Carver, bytes: u32) Buffers {
        const base = 16;
        const buffers: Buffers = .{
            .schema = carve_schema(carver, bytes),
            .nodes = carver.take(document_module.Node, bytes + base),
            .items = carver.take(kreate_data.StoryName, bytes + base),
        };
        assert(carver.counting or buffers.items.len == buffers.nodes.len);
        return buffers;
    }
};

/// The buffers that read a schema of `bytes` bytes, as `Buffers.carve` sizes them.
pub fn carve_schema(carver: *memory_carver.Carver, bytes: u32) schema_module.Buffers {
    const base = 16;
    const buffers: schema_module.Buffers = .{
        .declarations = carver.take(schema_module.Declaration, bytes / 4 + base),
        .members = carver.take(schema_module.Member, bytes / 2 + base),
        .types = carver.take(schema_module.Type, bytes + base),
        // Each node of a default's value takes a byte and more: `a: int = 0,`.
        .default_nodes = carver.take(document_module.Node, bytes / 2 + base),
    };
    assert(carver.counting or buffers.types.len == bytes + base);
    return buffers;
}

/// Every data file and enum schema of the story into the tree, then the item values.
pub fn add(state: *State) void {
    const files = state.imported.listing.files;
    for (files, 0..) |file, index| {
        if (file.kind == .document) add_data_file(state, @intCast(index));
    }
    for (files, 0..) |file, index| {
        if (file.kind == .schema and is_enum_schema(files, file)) {
            add_enum_schema(state, @intCast(index));
        }
    }
    for (state.buffers.data_files[0..state.data_files_count]) |data_file| {
        check_items(state, data_file);
    }
    for (files, 0..) |file, index| {
        if (file.kind == .schema and is_enum_schema(files, file)) {
            check_schema_items(state, @intCast(index), false);
        }
    }
}

/// A schema with no document beside it, other than a tool file's.
pub fn is_enum_schema(files: []const File, file: File) bool {
    assert(file.kind == .schema);
    if (story_files.depth_of(file.path) == 0) {
        for (tool_schemas) |name| if (std.mem.eql(u8, file.path, name)) return false;
    }
    const stem = file.path[0 .. file.path.len - "-schema".len];
    return find_file(files, stem) == null;
}

/// The file at `path`, in the sorted listing.
pub fn find_file(files: []const File, path: []const u8) ?u32 {
    var low: usize = 0;
    var high: usize = files.len;
    while (low < high) {
        const middle = low + (high - low) / 2;
        switch (std.mem.order(u8, files[middle].path, path)) {
            .eq => return @intCast(middle),
            .lt => low = middle + 1,
            .gt => high = middle,
        }
    }
    return null;
}

fn add_data_file(state: *State, document: u32) void {
    const files = state.imported.listing.files;
    const file = files[document];
    assert(file.kind == .document);
    assert(state.data_files_count < state.buffers.data_files.len);
    if (story_files.depth_of(file.path) == 0 and story_files.is_tool_document(file.path)) return;
    var schema_path_buffer: [1024 + "-schema".len]u8 = undefined;
    const schema_path = std.fmt.bufPrint(&schema_path_buffer, "{s}-schema", .{file.path}) catch
        unreachable;
    const schema = find_file(files, schema_path) orelse {
        const message = "a data file has its schema beside it: 'NAME.ziggy-schema'";
        return state.sink.add(file.path, .data, null, message);
    };
    const base = std.fs.path.basenamePosix(file.path);
    const stem = base[0 .. base.len - ".ziggy".len];
    if (stem.len == 0 or !story_files.is_name(stem)) {
        const message = "a data file's name is a name of its folder: an identifier, " ++
            "and no keyword";
        return state.sink.add(file.path, .data, null, message);
    }
    const index = state.data_files_count;
    var data_file: story_tree.DataFile = .{
        .name = state.intern(stem),
        .folder = state.buffers.file_folders[document],
        .document = document,
        .schema = schema,
    };
    const target: story_tree.Target = .{ .kind = .data_file, .index = index };
    if (state.insert(data_file.folder, data_file.name, target)) |found| {
        return add_name_clash(state, file.path, stem, found);
    }
    state.data_files_count += 1;
    const read = read_data_file(state, data_file);
    data_file.read = read != null;
    state.buffers.data_files[index] = data_file;
    if (read) |*it| {
        add_unions(state, schema, &it.schema);
        add_keyed_maps(state, data_file, it);
    }
}

/// A data file named like another name of its folder.
fn add_name_clash(
    state: *State,
    path: []const u8,
    stem: []const u8,
    found: story_tree.Target,
) void {
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    unit_names.write_quoted(&writer, "", stem) catch unreachable;
    switch (found.kind) {
        .folder => writer.writeAll(" is already a folder in this folder") catch unreachable,
        .data_file => unreachable,
        .declaration => {
            const first = state.buffers.declarations[found.index];
            writer.writeAll(" is already declared in this folder, at ") catch unreachable;
            const first_path = state.imported.listing.files[first.file].path;
            story_tree.write_path(&writer, first_path) catch unreachable;
            writer.print(":{d}:{d}", .{ first.place.line, first.place.column }) catch
                unreachable;
        },
    }
    state.sink.add(path, .duplicate_name, null, writer.buffered());
}

/// A data file's schema and document, read and checked, and the story's names in it.
pub const Read = struct {
    schema: schema_module.Schema,
    document: document_module.Document,
    found: kreate_data.Found,
};

pub const ReadError = schema_module.Error || document_module.Error || error{DocumentInvalid};

/// Reads `data_file`'s schema and document into `buffers` and checks them. On a failure,
/// `failed` is the file that failed and `diagnostic` says why, but for a full buffer.
pub fn read_file(
    files: []const File,
    data_file: story_tree.DataFile,
    buffers: Buffers,
    diagnostic: *kreate_data.Diagnostic,
    failed: *u32,
) ReadError!Read {
    const schema_file = files[data_file.schema];
    const document_file = files[data_file.document];
    assert(schema_file.kind == .schema and document_file.kind == .document);
    failed.* = data_file.schema;
    const schema = try schema_module.parse(
        schema_file.bytes,
        buffers.schema,
        schema_file.path,
        true,
        diagnostic,
    );
    failed.* = data_file.document;
    const document = try document_module.parse(
        document_file.bytes,
        buffers.nodes,
        document_file.path,
        diagnostic,
    );
    var found: kreate_data.Found = .{ .items = buffers.items };
    try kreate_data.check_finding(&document, &schema, document_file.path, diagnostic, &found);
    // A field the document leaves out reads as its default (§3.6.4).
    return .{ .schema = schema, .document = schema.read_defaults(document), .found = found };
}

/// The data file's schema and document, read and checked, or null after its diagnostic.
fn read_data_file(state: *State, data_file: story_tree.DataFile) ?Read {
    const files = state.imported.listing.files;
    var diagnostic: kreate_data.Diagnostic = .{};
    var failed: u32 = none;
    return read_file(files, data_file, state.buffers.data, &diagnostic, &failed) catch |failure| {
        return fail(state.sink, files[failed], &diagnostic, failure);
    };
}

/// The diagnostic kreate_data gave, or for a full buffer one of the whole file.
// lint: allow recursion: `sink.add` is the Sink's, not this file's `add`.
pub fn fail(
    sink: *story_diagnostics.Sink,
    file: File,
    diagnostic: *const kreate_data.Diagnostic,
    failure: anyerror,
) ?Read {
    switch (failure) {
        error.SchemaBufferFull, error.NodeBufferFull => {
            const message = "too dense to read: it has more than a file of its size may";
            sink.add(file.path, .too_dense, null, message);
        },
        else => {
            assert(diagnostic.line >= 1);
            sink.put(.{
                .path = file.path,
                .code = .data,
                .place = .{ .line = diagnostic.line, .column = diagnostic.column },
                .message = diagnostic.message(),
                .nearly = if (diagnostic.suggestion) |it|
                    .{ .path = file.path, .start = it.start, .end = it.end, .text = it.text }
                else
                    null,
            });
        },
    }
    return null;
}

pub fn place_of(source: []const u8, offset: u32) Place {
    assert(offset <= source.len);
    const place = core.source_place.place_of(source, offset);
    return .{ .line = place.line, .column = place.column };
}

/// Each union marked `kreate: enum` of the schema in `file`: an enum and its cases.
fn add_unions(state: *State, file: u32, schema: *const schema_module.Schema) void {
    const source = state.imported.listing.files[file].bytes;
    assert(schema.source.ptr == source.ptr);
    for (schema.declarations, 0..) |declaration, index| {
        if (declaration.kind != .@"union" or declaration.marker.kind != .@"enum") continue;
        const name = schema.declaration_name(@intCast(index));
        const enum_declaration: story_tree.Declaration = .{
            .kind = .@"enum",
            .name = state.intern(name),
            .scope = none,
            .folder = state.buffers.file_folders[file],
            .file = file,
            .unit = none,
            .place = place_of(source, declaration.name_start),
            .origin = .data_union,
        };
        if (merges(state, schema, @intCast(index), enum_declaration)) continue;
        const enum_index = state.declarations_count;
        if (state.add_declaration(enum_declaration) != null) continue;
        const first = declaration.first_member;
        for (schema.members_of(@intCast(index)), first..) |member, member_index| {
            _ = state.add_declaration(.{
                .kind = .item,
                .name = state.intern(schema.member_name(@intCast(member_index))),
                .scope = enum_index,
                .folder = enum_declaration.folder,
                .file = file,
                .unit = none,
                .place = place_of(source, member.name_start),
                .origin = .data_union,
            });
        }
    }
}

/// Whether a marked union is one an earlier schema declared, with the same cases in the
/// same order: then it is that enum. With other cases, both places are told.
fn merges(
    state: *State,
    schema: *const schema_module.Schema,
    union_index: u32,
    declaration: story_tree.Declaration,
) bool {
    const items_namespace: u32 = @backingInt(story_tree.Namespace.items);
    const found = story_tree.find_in(state.buffers.slots, items_namespace, declaration.name) orelse
        return false;
    if (found.kind != .declaration) return false;
    const first = state.buffers.declarations[found.index];
    if (first.kind != .@"enum" or first.origin != .data_union) return false;
    const members = schema.members_of(union_index);
    assert(found.index < state.declarations_count);
    var same = true;
    var count: u32 = 0;
    for (state.buffers.declarations[found.index + 1 .. state.declarations_count]) |item| {
        if (item.kind != .item or item.scope != found.index) break;
        const member = schema.declarations[union_index].first_member + count;
        same = same and count < members.len and
            std.mem.eql(u8, state.strings.strings().get(item.name), schema.member_name(member));
        count += 1;
    }
    if (same and count == members.len) return true;
    add_union_difference(state, declaration, first);
    add_union_difference(state, first, declaration);
    return true;
}

/// `the enum 'NodeKind' has other cases than at game.ziggy-schema:3:11`, at `here`.
fn add_union_difference(
    state: *State,
    here: story_tree.Declaration,
    there: story_tree.Declaration,
) void {
    assert(here.kind == .@"enum" and there.kind == .@"enum");
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    writer.writeAll("the enum ") catch unreachable;
    unit_names.write_quoted(&writer, "", state.strings.strings().get(here.name)) catch unreachable;
    writer.writeAll(" has other cases than at ") catch unreachable;
    story_tree.write_path(&writer, state.imported.listing.files[there.file].path) catch
        unreachable;
    writer.print(":{d}:{d}", .{ there.place.line, there.place.column }) catch unreachable;
    const path = state.imported.listing.files[here.file].path;
    state.sink.add(path, .data, here.place, writer.buffered());
}

/// Each map marked `kreate: enum NAME` of the document: the enum `NAME`, its keys the items,
/// at the first key.
fn add_keyed_maps(state: *State, data_file: story_tree.DataFile, read: *const Read) void {
    const document_file = state.imported.listing.files[data_file.document];
    assert(data_file.read);
    var enum_index: u32 = none;
    var enum_name: []const u8 = "";
    for (read.found.list()) |item| {
        if (item.kind != .declared) continue;
        const key_place = place_of(document_file.bytes, read.document.node(item.node).start);
        if (!std.mem.eql(u8, item.enum_name, enum_name)) {
            enum_name = item.enum_name;
            enum_index = state.declarations_count;
            const clash = state.add_declaration(.{
                .kind = .@"enum",
                .name = state.intern(enum_name),
                .scope = none,
                .folder = data_file.folder,
                .file = data_file.document,
                .unit = none,
                .place = key_place,
                .origin = .data_map,
            });
            if (clash != null) enum_index = none;
        }
        if (enum_index == none) continue;
        _ = state.add_declaration(.{
            .kind = .item,
            .name = state.intern(item.spelled(&read.document)),
            .scope = enum_index,
            .folder = data_file.folder,
            .file = data_file.document,
            .unit = none,
            .place = key_place,
            .origin = .data_map,
        });
    }
}

/// An enum schema's unions, once it parses as one.
fn add_enum_schema(state: *State, file_index: u32) void {
    const file = state.imported.listing.files[file_index];
    assert(file.kind == .schema);
    var diagnostic: kreate_data.Diagnostic = .{};
    const schema = schema_module.parse(
        file.bytes,
        state.buffers.data.schema,
        file.path,
        false,
        &diagnostic,
    ) catch |failure| {
        _ = fail(state.sink, file, &diagnostic, failure);
        return;
    };
    check_enum_schema(state, file, &schema);
    add_unions(state, file_index, &schema);
}

/// An enum schema's root is a struct without fields, and each union in it is marked
/// `kreate: enum` (§3.6.5): it names no value, only enums and their event data.
fn check_enum_schema(state: *State, file: File, schema: *const schema_module.Schema) void {
    assert(file.kind == .schema);
    const root = schema.types[schema.root_type];
    const is_struct = root.tag == .named and !root.optional and
        schema.declarations[root.child].kind == .@"struct";
    if (!is_struct) {
        const message = "an enum schema's root is a struct without fields";
        return state.sink.add(file.path, .data, null, message);
    }
    const fields = schema.members_of(root.child);
    if (fields.len > 0) {
        const message = "an enum schema's root has no fields: it names no value";
        const place = place_of(file.bytes, fields[0].name_start);
        state.sink.add(file.path, .data, place, message);
    }
    for (schema.declarations) |declaration| {
        if (declaration.kind != .@"union" or declaration.marker.kind == .@"enum") continue;
        const message = "an enum schema's unions are marked 'kreate: enum'";
        state.sink.add(file.path, .data, place_of(file.bytes, declaration.name_start), message);
    }
}

/// Each value of the data file marked `kreate: item NAME` is an item of the enum `NAME`, and
/// so is each default of such a field, and each such marker of its schema names an enum.
fn check_items(state: *State, data_file: story_tree.DataFile) void {
    if (!data_file.read) return;
    // It read once without a diagnostic, so it reads again so.
    const read = read_data_file(state, data_file).?;
    const document_file = state.imported.listing.files[data_file.document];
    for (read.found.list()) |item| {
        if (item.kind != .used) continue;
        const enum_index = find_enum(state, item.enum_name) orelse continue;
        const name = item.spelled(&read.document);
        if (is_item_of(state, name, enum_index)) continue;
        const start = read.document.node(item.node).start;
        put_no_item(state, document_file, start, name, item.enum_name, enum_index);
    }
    check_default_items(state, data_file, &read);
    check_schema_items(state, data_file.schema, true);
}

/// Each default of a field marked `kreate: item NAME` is an item of `NAME` (§3.6.4).
fn check_default_items(state: *State, data_file: story_tree.DataFile, read: *const Read) void {
    const schema = &read.schema;
    const schema_file = state.imported.listing.files[data_file.schema];
    assert(schema.source.ptr == schema_file.bytes.ptr);
    for (schema.members, 0..) |member, index| {
        if (member.marker.kind != .item) continue;
        const value = schema.default_value(@intCast(index)) orelse continue;
        // A default of an item is one, or null (schema_defaults.zig).
        if (read.document.node(value).tag != .@"enum") continue;
        const enum_index = find_enum(state, member.marker.name) orelse continue;
        const name = read.document.name(value);
        if (is_item_of(state, name, enum_index)) continue;
        const start = read.document.node(value).start;
        put_no_item(state, schema_file, start, name, member.marker.name, enum_index);
    }
}

fn is_item_of(state: *const State, name: []const u8, enum_index: u32) bool {
    assert(state.buffers.declarations[enum_index].kind == .@"enum");
    const items_namespace: u32 = @backingInt(story_tree.Namespace.items);
    const id = state.strings.find(name) orelse return false;
    const slots = state.buffers.slots;
    const target = story_tree.find_in(slots, items_namespace, id) orelse return false;
    if (target.kind != .declaration) return false;
    const declaration = state.buffers.declarations[target.index];
    return declaration.kind == .item and declaration.scope == enum_index;
}

/// `'.name' is no item of 'Enum'`, at byte `start` of `file`, with the nearest item.
fn put_no_item(
    state: *State,
    file: File,
    start: u32,
    name: []const u8,
    enum_name: []const u8,
    enum_index: u32,
) void {
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    unit_names.write_quoted(&writer, ".", name) catch unreachable;
    writer.writeAll(" is no item of ") catch unreachable;
    unit_names.write_quoted(&writer, "", enum_name) catch unreachable;
    var nearest: Nearest = .init(name);
    if (state.sink.has_room()) offer_items(state, &nearest, enum_index);
    state.sink.put(.{
        .path = file.path,
        .code = .data,
        .place = place_of(file.bytes, start),
        .message = writer.buffered(),
        .nearly = nearly_at(&nearest, file, start),
    });
}

fn offer_items(state: *const State, nearest: *Nearest, enum_index: u32) void {
    const slots = state.buffers.slots;
    const strings = state.strings.strings();
    const declarations = state.buffers.declarations[0..state.declarations_count];
    story_suggestions.offer_items(nearest, strings, slots, declarations, enum_index);
}

/// The edit that writes the name `nearest` found for the one in the quotes, or after the dot,
/// at byte `start` of the data file `file`.
fn nearly_at(nearest: *const Nearest, file: File, start: u32) ?story_diagnostics.Edit {
    const span = story_suggestions.text_span(file.bytes, start, nearest.word) orelse return null;
    return story_suggestions.edit_at(nearest, file.path, span);
}

/// The enum named `name`, if one is: else null, and the diagnostic is the caller's.
fn find_enum(state: *const State, name: []const u8) ?u32 {
    const id = state.strings.find(name) orelse return null;
    const items_namespace: u32 = @backingInt(story_tree.Namespace.items);
    const found = story_tree.find_in(state.buffers.slots, items_namespace, id) orelse return null;
    if (found.kind != .declaration) return null;
    if (state.buffers.declarations[found.index].kind != .@"enum") return null;
    return found.index;
}

/// Each `kreate: item NAME` marker of the schema in `file` names an enum.
fn check_schema_items(state: *State, file_index: u32, has_document: bool) void {
    const file = state.imported.listing.files[file_index];
    var diagnostic: kreate_data.Diagnostic = .{};
    const schema = schema_module.parse(
        file.bytes,
        state.buffers.data.schema,
        file.path,
        has_document,
        &diagnostic,
    ) catch return;
    for (schema.members) |member| check_marker(state, file, member.marker);
    check_marker(state, file, schema.root_marker);
    for (schema.declarations, 0..) |declaration, index| {
        if (!declaration.holds_slots) continue;
        for (schema.members_of(@intCast(index))) |slot| check_slot(state, file, slot.marker);
    }
}

/// A text template steps from an item slot into the item's entry (§3.6.11), so the slot's enum
/// is a keyed map's.
fn check_slot(state: *State, file: File, marker: schema_module.Marker) void {
    if (marker.kind != .item) return;
    // One that names no enum is told by `check_marker`.
    const found = find_enum(state, marker.name) orelse return;
    if (state.buffers.declarations[found].origin == .data_map) return;
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    writer.writeAll("a slot's item has an entry, but ") catch unreachable;
    unit_names.write_quoted(&writer, "", marker.name) catch unreachable;
    writer.writeAll(" is no keyed map's enum") catch unreachable;
    state.sink.add(file.path, .data, place_of(file.bytes, marker.start), writer.buffered());
}

fn check_marker(state: *State, file: File, marker: schema_module.Marker) void {
    assert(file.kind == .schema);
    if (marker.kind != .item) return;
    if (find_enum(state, marker.name) != null) return;
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    unit_names.write_quoted(&writer, "", marker.name) catch unreachable;
    writer.writeAll(" names no enum") catch unreachable;
    var nearest: Nearest = .init(marker.name);
    for (state.buffers.declarations[0..state.declarations_count]) |declaration| {
        if (declaration.kind != .@"enum") continue;
        nearest.offer(state.strings.strings().get(declaration.name));
    }
    const start = marker.name_start(file.bytes);
    const span: story_suggestions.Span = .{
        .start = start,
        .end = start + @as(u32, @intCast(marker.name.len)),
    };
    state.sink.put(.{
        .path = file.path,
        .code = .data,
        .place = place_of(file.bytes, marker.start),
        .message = writer.buffered(),
        .nearly = story_suggestions.edit_at(&nearest, file.path, span),
    });
}
