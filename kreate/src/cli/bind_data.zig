//! The data half of `kreate bind --zig` (bind.zig, spec §11.3.3, §11.3.4.1): `DataFile`, an
//! item per data file, and in `data` a namespace per file with its schema's structs and
//! unions as Zig types, nested as the schema nests them. `int` is an `i32` and `float` an
//! `f32`, as the story reads them; a map is a `std.EnumArray` where an enum keys it, else a
//! list of `Entry`s in written order; an item is its enum's Zig `enum`, and an area's path, a
//! marked field or a marked map's key, the story's `Area`. A union marked
//! `kreate: enum` is the story's enum. A field of plain `any`, which nothing reads, is left
//! out.
//!
//! shortcut: a struct that holds itself as `?T` (not in a list or a map) is written as it
//! is, and Zig says that it depends on itself. Give the decoder pointers if a story needs it.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const kreate_data = @import("kreate_data");
const Binding = @import("bind.zig").Binding;

const limits = core.limits;
const schema_module = kreate_data.schema;
const Schema = schema_module.Schema;
const Marker = schema_module.Marker;
const Writer = std.Io.Writer;
const fmtId = std.zig.fmtId;
const none = schema_module.none;

/// A data file whose value has a Zig type.
const File = struct {
    schema: *const Schema,
    /// Its schema's path, for problems.
    schema_path: []const u8,
    /// Its path in the story: `market`, `fair.prices`.
    path: []const u8,
};

pub fn write_types(binding: *Binding) Binding.Error!void {
    const writer = binding.writer;
    const files = try typed_files(binding);
    try writer.writeAll("/// The story's data files, for `Bound.data` and `Bound.text`.\n" ++
        "pub const DataFile = enum ");
    if (files.len == 0) return writer.writeAll("{};\n\n");
    try writer.writeAll("{\n");
    for (files) |file| try writer.print("    {f},\n", .{std.zig.fmtIdP(file.path)});
    try writer.writeAll(
        \\};
        \\
        \\const story = @This();
        \\
        \\/// Each data file's types, by its schema's names.
        \\pub const data = struct {
        \\
    );
    for (files, 0..) |file, index| {
        if (index > 0) try writer.writeAll("\n");
        try writer.print("    pub const {f} = struct {{\n", .{fmtId(file.path)});
        try write_declarations(binding, file);
        try writer.writeAll("    };\n");
    }
    try writer.writeAll("};\n\n");
}

/// `.data_file` and `.data` of the bindings' names.
pub fn write_names(binding: *Binding) Binding.Error!void {
    const writer = binding.writer;
    const files = try typed_files(binding);
    try writer.writeAll("    .data_file = DataFile,\n");
    if (files.len == 0) return writer.writeAll("    .data = &.{},\n");
    try writer.writeAll("    .data = &.{\n");
    for (files) |file| {
        const schema = file.schema;
        try writer.print("        .{{ .path = \"{s}\", .type = ", .{file.path});
        try write_type(writer, file, schema.root_type, schema.root_marker);
        try writer.writeAll(", .texts = &.{");
        try write_texts(writer, file);
        try writer.writeAll("}");
        try write_templates(writer, file);
        try writer.writeAll(" },\n");
    }
    try writer.writeAll("    },\n");
}

fn typed_files(binding: *Binding) Binding.Error![]const File {
    const linked = binding.linked;
    const reads = linked.documents.reads;
    assert(reads.len == linked.tree.data_files.len);
    const files = try binding.arena.alloc(File, reads.len);
    var count: u32 = 0;
    for (linked.tree.data_files, reads) |data_file, *read| {
        // A linked story's data files all read.
        const schema = &read.*.?.schema;
        if (!has_type(schema, schema.root_type, schema.root_marker)) continue;
        files[count] = .{
            .schema = schema,
            .schema_path = linked.files[data_file.schema].path,
            .path = try path_of(binding, data_file.folder, data_file.name),
        };
        count += 1;
    }
    return files[0..count];
}

/// `fair.prices`: a name in a folder, by its path from the root.
fn path_of(
    binding: *Binding,
    folder: u32,
    name: @FieldType(@import("compiler").story_tree.DataFile, "name"),
) Binding.Error![]const u8 {
    const tree = &binding.linked.tree;
    var path = tree.strings.get(name);
    var at = folder;
    for (0..limits.folder_depth_max + 1) |_| {
        // The root's own name is empty.
        if (at == 0) return path;
        const outer = tree.strings.get(tree.folders[at].name);
        path = try std.mem.concat(binding.arena, u8, &.{ outer, ".", path });
        at = tree.folders[at].parent;
    }
    unreachable;
}

/// Every struct and union of the schema but the story's enums, nested as written: a
/// declaration comes right after its parent's fields, before the parent's next one.
fn write_declarations(binding: *Binding, file: File) Binding.Error!void {
    const writer = binding.writer;
    const schema = file.schema;
    var open: core.BoundedStack(u32, limits.parser_nesting_max) = .{};
    // Whether the container that is open holds nothing yet.
    var empty = true;
    for (schema.declarations, 0..) |declaration, index| {
        if (is_in_story_enum(schema, @intCast(index))) continue;
        for (0..limits.parser_nesting_max + 1) |_| {
            const top = open.top() orelse break;
            if (top.* == declaration.parent) break;
            _ = open.pop();
            try write_indent(writer, open.count);
            try writer.writeAll("};\n");
            empty = false;
        }
        if (!empty) try writer.writeAll("\n");
        try write_indent(writer, open.count);
        // The parser nests no deeper.
        open.push(@intCast(index)) catch unreachable;
        const name = schema.declaration_name(@intCast(index));
        try writer.print("pub const {f} = {s} {{\n", .{
            fmtId(name),
            switch (declaration.kind) {
                .@"struct" => "struct",
                .@"union" => if (has_payload(schema, @intCast(index))) "union(enum)" else "enum",
            },
        });
        empty = !try write_members(binding, file, @intCast(index), open.count);
    }
    while (open.pop()) |_| {
        try write_indent(writer, open.count);
        try writer.writeAll("};\n");
    }
}

/// Whether the declaration is a union marked `kreate: enum`, or stands in one, where nothing
/// else can name it: a data file's marked union carries no values.
fn is_in_story_enum(schema: *const Schema, index: u32) bool {
    assert(index < schema.declarations.len);
    var at = index;
    for (0..limits.parser_nesting_max + 1) |_| {
        const declaration = schema.declarations[at];
        if (declaration.kind == .@"union" and declaration.marker.kind == .@"enum") return true;
        at = declaration.parent;
        if (at == none) return false;
    }
    unreachable;
}

/// The indentation of a declaration nested in `depth` others.
fn write_indent(writer: *Writer, depth: u32) Writer.Error!void {
    assert(depth <= limits.parser_nesting_max);
    for (0..depth + 2) |_| try writer.writeAll("    ");
}

fn has_payload(schema: *const Schema, declaration: u32) bool {
    for (schema.members_of(declaration)) |member| if (member.type != none) return true;
    return false;
}

/// The fields of a struct or the cases of a union; whether it has any.
fn write_members(binding: *Binding, file: File, declaration: u32, depth: u32) Writer.Error!bool {
    const writer = binding.writer;
    const schema = file.schema;
    const is_struct = schema.declarations[declaration].kind == .@"struct";
    const first = schema.declarations[declaration].first_member;
    var written = false;
    for (schema.members_of(declaration), first..) |member, index| {
        const typed = member.type == none or has_type(schema, member.type, member.marker);
        if (!typed and is_struct) continue;
        if (!typed) {
            report_case(binding, file, @intCast(index));
            continue;
        }
        written = true;
        try write_indent(writer, depth);
        try writer.print("{f}", .{std.zig.fmtIdP(schema.member_name(@intCast(index)))});
        if (member.type != none) {
            try writer.writeAll(": ");
            // An item slot may always be null, `any` as `?any` (§3.6.11), whose type writes
            // its own `?`.
            const found = schema.types[member.type];
            const is_item_slot = schema.declarations[declaration].holds_slots and
                found.tag == .any;
            if (is_item_slot and !found.optional) try writer.writeAll("?");
            try write_type(writer, file, member.type, member.marker);
            try write_default(writer, schema, @intCast(index));
        }
        try writer.writeAll(",\n");
    }
    return written;
}

/// ` = 0`: the field's default, as the schema gives it (§3.6.4), so the Zig type says the same
/// as the schema. A union's case with a value gets none, as a decode can't compare one: it
/// writes the schema's.
fn write_default(writer: *Writer, schema: *const Schema, member: u32) Writer.Error!void {
    const value = schema.default_value(member) orelse return;
    const empty: kreate_data.document.Document = .{ .source = schema.source, .nodes = &.{} };
    const document = schema.read_defaults(empty);
    const text = document.text(value);
    assert(text.len > 0);
    switch (document.node(value).tag) {
        .null, .integer, .true, .false => try writer.print(" = {s}", .{text}),
        .float => if (std.mem.eql(u8, text, "nan")) {
            try writer.writeAll(" = std.math.nan(f32)");
        } else if (std.mem.endsWith(u8, text, "inf")) {
            try writer.print(" = {s}std.math.inf(f32)", .{text[0 .. text.len - "inf".len]});
        } else {
            try writer.print(" = {s}", .{text});
        },
        .@"enum" => try writer.print(" = .{f}", .{fmtId(document.name(value))}),
        .@"union" => {},
        // A default is no string, list, struct or map (schema_defaults.zig).
        else => unreachable,
    }
}

fn report_case(binding: *Binding, file: File, member: u32) void {
    const start = file.schema.members[member].name_start;
    const place = core.source_place.place_of(file.schema.source, start);
    binding.problems += 1;
    binding.err.print("{s}:{d}:{d}: the case '{s}' holds 'any', which has no Zig type\n", .{
        file.schema_path,
        place.line,
        place.column,
        file.schema.member_name(member),
    }) catch {};
}

/// Whether a value of `type_index` has a Zig type: plain `any` has none.
fn has_type(schema: *const Schema, type_index: u32, marker: Marker) bool {
    var at = type_index;
    for (0..limits.data_nesting_max + 1) |_| {
        const found = schema.types[at];
        switch (found.tag) {
            .slice, .map => at = found.child,
            .any => return marker.kind == .item,
            else => return true,
        }
    }
    unreachable;
}

/// `?[]const story.data.cards.Card`: a schema type, read from its first prefix on.
fn write_type(writer: *Writer, file: File, type_index: u32, marker: Marker) Writer.Error!void {
    const schema = file.schema;
    assert(has_type(schema, type_index, marker));
    var at = type_index;
    var brackets: u32 = 0;
    for (0..limits.data_nesting_max + 1) |_| {
        const found = schema.types[at];
        if (found.optional) try writer.writeAll("?");
        switch (found.tag) {
            .slice => try writer.writeAll("[]const "),
            .map => {
                brackets += 1;
                // Only the outermost map is a marked field's or root's own.
                if (marker.kind == .@"enum" and at == type_index) {
                    try writer.print("std.EnumArray(story.{f}, ", .{fmtId(marker.name)});
                } else if (marker.kind == .area and at == type_index) {
                    try writer.writeAll("[]const kreate.bindings.KeyedEntry(story.Area, ");
                } else {
                    try writer.writeAll("[]const kreate.bindings.Entry(");
                }
            },
            // A marked map's marker is its keys'.
            .bytes => try writer.writeAll(if (marker.kind == .area and at == type_index)
                "story.Area"
            else
                "[]const u8"),
            // Its range is its own, as only an int's marker is one.
            .int => try writer.writeAll(@tagName(marker.range.word())),
            .float => try writer.writeAll("f32"),
            .bool => try writer.writeAll("bool"),
            .any => try writer.print("story.{f}", .{fmtId(marker.name)}),
            .named => try write_reference(writer, file, found.child),
        }
        if (found.tag != .slice and found.tag != .map) break;
        at = found.child;
    } else unreachable;
    for (0..brackets) |_| try writer.writeAll(")");
}

/// `story.data.market.Market.Spices`, or the story's enum `story.CardKind`: from the file's
/// top, as a schema's name may be an enum's too.
fn write_reference(writer: *Writer, file: File, declaration: u32) Writer.Error!void {
    const schema = file.schema;
    const marker = schema.declarations[declaration].marker;
    if (marker.kind == .@"enum") {
        return writer.print("story.{f}", .{fmtId(schema.declaration_name(declaration))});
    }
    var names: core.BoundedStack(u32, limits.parser_nesting_max) = .{};
    var at = declaration;
    for (0..limits.parser_nesting_max) |_| {
        // The parser nests no deeper.
        names.push(at) catch unreachable;
        at = schema.declarations[at].parent;
        if (at == none) break;
    } else unreachable;
    try writer.print("story.data.{f}", .{fmtId(file.path)});
    while (names.pop()) |name| {
        try writer.print(".{f}", .{fmtId(schema.declaration_name(name))});
    }
}

/// Each field marked `kreate: text`: its struct and its name.
fn write_texts(writer: *Writer, file: File) Writer.Error!void {
    const schema = file.schema;
    var count: u32 = 0;
    for (schema.declarations, 0..) |declaration, index| {
        for (schema.members_of(@intCast(index)), declaration.first_member..) |member, place| {
            if (member.marker.kind != .text) continue;
            assert(declaration.kind == .@"struct");
            if (count == 0) try writer.writeAll("\n");
            count += 1;
            try writer.writeAll("            .{ .type = ");
            try write_reference(writer, file, @intCast(index));
            try writer.print(", .field = \"{s}\" }},\n", .{schema.member_name(@intCast(place))});
        }
    }
    if (count > 0) try writer.writeAll("        ");
}

/// Each text template: its struct, its name, and the struct of its slots.
fn write_templates(writer: *Writer, file: File) Writer.Error!void {
    const schema = file.schema;
    var count: u32 = 0;
    for (schema.declarations, 0..) |declaration, index| {
        for (schema.members_of(@intCast(index)), declaration.first_member..) |member, place| {
            if (member.marker.kind != .template or declaration.kind != .@"struct") continue;
            try writer.writeAll(if (count == 0) ", .templates = &.{\n" else "");
            count += 1;
            try writer.writeAll("            .{\n                .type = ");
            try write_reference(writer, file, @intCast(index));
            const name = schema.member_name(@intCast(place));
            const indent = "                ";
            try writer.print(",\n" ++ indent ++ ".field = \"{s}\",\n", .{name});
            try writer.writeAll(indent ++ ".slots = ");
            try write_reference(writer, file, member.marker.slots);
            try writer.writeAll(",\n            },\n");
        }
    }
    if (count > 0) try writer.writeAll("        }");
}
