//! The tool files that are documents (spec §3.7, §13.2.8, M3.2.4): `story.ziggy`, the
//! manifest, and `cast.ziggy`, the cast, at the story's root or beside a single-file story.
//! Each is read with its schema beside it and checked against it, and the schema against
//! kreate's template (story_templates.zig): every field of the template, of the same type and
//! marker, the root's marker too; the game's own fields are the game's. Their paths for the
//! host are followed as a data file's are (story_references.zig).

const std = @import("std");
const assert = std.debug.assert;
const kreate_data = @import("kreate_data");
const unit_names = @import("unit_names.zig");
const unit_module = @import("unit.zig");
const memory_carver = @import("memory_carver.zig");
const story_import = @import("story_import.zig");
const story_diagnostics = @import("story_diagnostics.zig");
const story_tree = @import("story_tree.zig");
const story_data = @import("story_data.zig");
const story_files = @import("story_files.zig");
const story_references = @import("story_references.zig");
const story_templates = @import("story_templates.zig");

const schema_module = kreate_data.schema;
const Schema = schema_module.Schema;
const Marker = schema_module.Marker;
const Carver = memory_carver.Carver;
const Sink = story_diagnostics.Sink;
const Imported = story_import.Imported;
const Tree = story_tree.Tree;
const Read = story_data.Read;
const File = story_files.File;
const Template = story_templates.Template;
const none = story_tree.none;

/// What the tool files give the link.
pub const Tools = struct {
    /// The manifest's `start` area, in the tree, or `none`.
    start: u32 = none,
};

const Buffers = struct {
    /// Each tool file's, as long as its longer file.
    files: [story_templates.all.len]story_data.Buffers,
    template: schema_module.Buffers,

    fn carve(carver: *Carver, imported: *const Imported) Buffers {
        var buffers: Buffers = undefined;
        for (story_templates.all, &buffers.files) |template, *file_buffers| {
            file_buffers.* = .carve(carver, tool_bytes(imported, template));
        }
        var template_bytes: u32 = 0;
        for (story_templates.all) |template| {
            template_bytes = @max(template_bytes, @as(u32, @intCast(template.schema.len)));
        }
        buffers.template = story_data.carve_schema(carver, template_bytes);
        assert(template_bytes > 0);
        return buffers;
    }
};

/// The longer of a tool file's document and its schema, or 0 for one the story lacks.
fn tool_bytes(imported: *const Imported, template: Template) u32 {
    const files = imported.listing.files;
    var bytes: u32 = 0;
    if (story_data.find_file(files, template.path)) |index| {
        bytes = @intCast(files[index].bytes.len);
    }
    var path_buffer: [64]u8 = undefined;
    if (story_data.find_file(files, schema_path(&path_buffer, template))) |index| {
        bytes = @max(bytes, @as(u32, @intCast(files[index].bytes.len)));
    }
    return bytes;
}

fn schema_path(buffer: *[64]u8, template: Template) []const u8 {
    assert(template.path.len + "-schema".len <= buffer.len);
    return std.fmt.bufPrint(buffer, "{s}-schema", .{template.path}) catch unreachable;
}

/// The bytes of memory `check` needs.
pub fn memory_bytes(imported: *const Imported) u64 {
    var carver: Carver = .counting_only;
    _ = Buffers.carve(&carver, imported);
    assert(carver.used > 0);
    return carver.used;
}

const Checking = struct {
    imported: *const Imported,
    tree: *const Tree,
    sink: *Sink,
};

/// Reads and checks the story's tool files in `memory`, `memory_bytes` long.
pub fn check(
    imported: *const Imported,
    tree: *const Tree,
    memory: []align(memory_carver.alignment_max) u8,
    sink: *Sink,
) Tools {
    assert(memory.len >= memory_bytes(imported));
    assert(tree.folders.len >= 1);
    const checking: *const Checking = &.{ .imported = imported, .tree = tree, .sink = sink };
    var carver: Carver = .init(memory);
    const buffers: Buffers = .carve(&carver, imported);
    var tools: Tools = .{};
    for (story_templates.all, buffers.files) |template, file_buffers| {
        const document = story_data.find_file(imported.listing.files, template.path) orelse
            continue;
        const read = read_tool(checking, template, document, file_buffers) orelse continue;
        const file = imported.listing.files[document];
        check_template(checking, template, &read, buffers.template);
        for (read.found.list()) |name| {
            const kind: unit_module.DeclarationKind = switch (name.kind) {
                .area => .area,
                .character => .character,
                .declared, .used => continue,
            };
            const found = story_references.follow(imported, tree, sink, file, &read, name, kind);
            if (std.mem.eql(u8, template.path, story_templates.manifest.path) and kind == .area) {
                tools.start = found orelse none;
            }
        }
    }
    return tools;
}

/// The tool file `document` and its schema, read and checked, or null after a diagnostic.
fn read_tool(
    checking: *const Checking,
    template: Template,
    document: u32,
    buffers: story_data.Buffers,
) ?Read {
    const files = checking.imported.listing.files;
    assert(std.mem.eql(u8, files[document].path, template.path));
    var path_buffer: [64]u8 = undefined;
    const schema = story_data.find_file(files, schema_path(&path_buffer, template)) orelse {
        var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
        const message = std.fmt.bufPrint(&buffer, "a tool file has its schema beside it: " ++
            "'{s}-schema'", .{template.path}) catch unreachable;
        checking.sink.add(template.path, .tool, null, message);
        return null;
    };
    const tool_file: story_tree.DataFile = .{
        .name = @import("unit_strings.zig").empty,
        .folder = 0,
        .document = document,
        .schema = schema,
    };
    var diagnostic: kreate_data.Diagnostic = .{};
    var failed: u32 = none;
    return story_data.read_file(files, tool_file, buffers, &diagnostic, &failed) catch |failure| {
        return story_data.fail(checking.sink, files[failed], &diagnostic, failure);
    };
}

/// A pair of types to compare: the template's and the tool file schema's, and the field of
/// the schema whose type holds them, `none` for the root.
const Pair = struct { template: u32, schema: u32, field: u32 };

/// The deepest a template's types nest, with room.
const pairs_max = 16;

/// The schema of `read` holds every field of the template, of the same type and marker.
fn check_template(
    checking: *const Checking,
    template: Template,
    read: *const Read,
    buffers: schema_module.Buffers,
) void {
    var diagnostic: kreate_data.Diagnostic = .{};
    // kreate's own templates parse.
    const expected = schema_module.parse(template.schema, buffers, "", true, &diagnostic) catch
        unreachable;
    const schema = &read.schema;
    const path = schema_path_of(checking, template);
    if (!same_marker(expected.root_marker, schema.root_marker)) {
        return report_root(checking, path, &expected);
    }
    var stack: [pairs_max]Pair = undefined;
    stack[0] = .{ .template = expected.root_type, .schema = schema.root_type, .field = none };
    var count: u32 = 1;
    var steps: u32 = 0;
    while (count > 0) : (steps += 1) {
        // A template's types are a tree of few nodes: each is popped once.
        assert(steps < expected.types.len);
        count -= 1;
        const pair = stack[count];
        const wanted = expected.types[pair.template];
        const found = schema.types[pair.schema];
        if (wanted.tag != found.tag or wanted.optional != found.optional) {
            report_type(checking, path, &expected, schema, pair);
            continue;
        }
        switch (wanted.tag) {
            .slice, .map => {
                assert(count < stack.len);
                stack[count] = .{
                    .template = wanted.child,
                    .schema = found.child,
                    .field = pair.field,
                };
                count += 1;
            },
            .named => count = compare_named(checking, path, &expected, schema, pair, &stack, count),
            .bytes, .int, .float, .bool, .any => {},
        }
    }
}

fn schema_path_of(checking: *const Checking, template: Template) []const u8 {
    var path_buffer: [64]u8 = undefined;
    const files = checking.imported.listing.files;
    // A tool file that read has its schema.
    const index = story_data.find_file(files, schema_path(&path_buffer, template)).?;
    return files[index].path;
}

/// Each field of the template's declaration in the schema's, of the same marker, its types
/// pushed onto `stack` after `count`; the count after them.
fn compare_named(
    checking: *const Checking,
    path: []const u8,
    expected: *const Schema,
    schema: *const Schema,
    pair: Pair,
    stack: *[pairs_max]Pair,
    count: u32,
) u32 {
    const wanted = expected.types[pair.template].child;
    const found = schema.types[pair.schema].child;
    if (expected.declarations[wanted].kind != schema.declarations[found].kind) {
        report_type(checking, path, expected, schema, pair);
        return count;
    }
    var pushed = count;
    const first = expected.declarations[wanted].first_member;
    for (expected.members_of(wanted), first..) |member, member_index| {
        const name = expected.member_name(@intCast(member_index));
        const field = schema.find_member(found, name) orelse {
            report_missing(checking, path, schema, found, name);
            continue;
        };
        if (!same_marker(member.marker, schema.members[field].marker)) {
            report_marker(checking, path, expected, schema, @intCast(member_index), field);
            continue;
        }
        if (member.type == schema_module.none) continue;
        assert(pushed < stack.len);
        stack[pushed] = .{
            .template = member.type,
            .schema = schema.members[field].type,
            .field = field,
        };
        pushed += 1;
    }
    return pushed;
}

fn same_marker(a: Marker, b: Marker) bool {
    return a.kind == b.kind and a.limit == b.limit and std.mem.eql(u8, a.name, b.name);
}

/// `kreate's template has the root '{:}Member', marked 'kreate: character'`.
fn report_root(checking: *const Checking, path: []const u8, expected: *const Schema) void {
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // A type of the template and a marker fit.
    writer.writeAll("kreate's template has the root ") catch unreachable;
    write_type(&writer, expected, expected.root_type);
    writer.writeAll(", ") catch unreachable;
    write_marker(&writer, expected.root_marker);
    checking.sink.add(path, .tool, null, writer.buffered());
}

/// `'tones' is '[]bytes' in kreate's template`, at the field, or the root's.
fn report_type(
    checking: *const Checking,
    path: []const u8,
    expected: *const Schema,
    schema: *const Schema,
    pair: Pair,
) void {
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // A name, cut, a type of the template and a few words fit.
    if (pair.field == none) {
        writer.writeAll("the root") catch unreachable;
    } else {
        unit_names.write_quoted(&writer, "", schema.member_name(pair.field)) catch unreachable;
    }
    writer.writeAll(" holds ") catch unreachable;
    write_type(&writer, expected, pair.template);
    writer.writeAll(" in kreate's template") catch unreachable;
    const place = if (pair.field == none)
        null
    else
        story_data.place_of(schema.source, schema.members[pair.field].name_start);
    checking.sink.add(path, .tool, place, writer.buffered());
}

/// `'tones' is missing: kreate's template has it`, at the declaration.
fn report_missing(
    checking: *const Checking,
    path: []const u8,
    schema: *const Schema,
    declaration: u32,
    name: []const u8,
) void {
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // A name and a few words fit.
    unit_names.write_quoted(&writer, "", name) catch unreachable;
    writer.writeAll(" is missing: kreate's template has it") catch unreachable;
    const place = story_data.place_of(schema.source, schema.declarations[declaration].name_start);
    checking.sink.add(path, .tool, place, writer.buffered());
}

/// `'start' is marked 'kreate: area' in kreate's template`, at the field.
fn report_marker(
    checking: *const Checking,
    path: []const u8,
    expected: *const Schema,
    schema: *const Schema,
    template_member: u32,
    field: u32,
) void {
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // A name, cut, a marker and a few words fit.
    unit_names.write_quoted(&writer, "", schema.member_name(field)) catch unreachable;
    writer.writeAll(" is ") catch unreachable;
    write_marker(&writer, expected.members[template_member].marker);
    writer.writeAll(" in kreate's template") catch unreachable;
    const place = story_data.place_of(schema.source, schema.members[field].name_start);
    checking.sink.add(path, .tool, place, writer.buffered());
}

/// A type as the template spells it: `'[]bytes'`, `'?int'`, `'{:}Member'`.
fn write_type(writer: *std.Io.Writer, expected: *const Schema, type_index: u32) void {
    writer.writeAll("'") catch unreachable;
    var index = type_index;
    var steps: u32 = 0;
    while (true) : (steps += 1) {
        // Each step goes one type deeper into the template's few.
        assert(steps < expected.types.len);
        const found = expected.types[index];
        if (found.optional) writer.writeAll("?") catch unreachable;
        switch (found.tag) {
            .slice => writer.writeAll("[]") catch unreachable,
            .map => writer.writeAll("{:}") catch unreachable,
            .named => {
                const name = expected.declaration_name(found.child);
                writer.print("{s}'", .{name}) catch unreachable;
                return;
            },
            .bytes, .int, .float, .bool, .any => {
                writer.print("{t}'", .{found.tag}) catch unreachable;
                return;
            },
        }
        index = found.child;
    }
}

/// `marked 'kreate: area'`, `marked 'kreate: text 16'`, `unmarked`.
fn write_marker(writer: *std.Io.Writer, marker: Marker) void {
    if (marker.kind == .none) return writer.writeAll("unmarked") catch unreachable;
    writer.print("marked 'kreate: {t}", .{marker.kind}) catch unreachable;
    if (marker.limit > 0) writer.print(" {d}", .{marker.limit}) catch unreachable;
    if (marker.name.len > 0) writer.print(" {s}", .{marker.name}) catch unreachable;
    writer.writeAll("'") catch unreachable;
}
