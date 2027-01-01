//! The tool files that are documents (spec §3.7, §13.2.8, M3.2.4): `story.ziggy`, the
//! manifest, `cast.ziggy`, the cast, and `snippets.ziggy`, which only the editors read, at the
//! story's root or beside a single-file story.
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
const story_plurals = @import("story_plurals.zig");
const story_references = @import("story_references.zig");
const story_templates = @import("story_templates.zig");
const story_resolve = @import("story_resolve.zig");
const story_cast = @import("story_cast.zig");
const story_tags = @import("story_tags.zig");
const limits = @import("core").limits;
const languages = @import("core").languages;

const schema_module = kreate_data.schema;
const document_module = kreate_data.document;
const values = kreate_data.values;
const Resolved = story_resolve.Resolved;
const Unit = unit_module.Unit;
const Place = story_diagnostics.Place;
const unit_strings = @import("unit_strings.zig");
const StringId = unit_strings.StringId;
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
    /// Where a stand-alone reader starts (spec §8.2.1), in the tree: the manifest's `start`
    /// area, else the first area of `story.krt` or of the single file, else `none`.
    start: u32 = none,
    /// The manifest's languages, the source language first; none without a manifest.
    languages: []const languages.Code = &.{},
    /// The language the story is written in: English without a manifest, null when the
    /// manifest's languages have a fault, which is told.
    source: ?languages.Language = .english,
};

const Buffers = struct {
    /// Each tool file's, as long as its longer file.
    files: [story_templates.all.len]story_data.Buffers,
    template: schema_module.Buffers,
    /// Each declaration's entry in the cast, `none` for none.
    entries: []u32,
    /// The tag schema's.
    tags: schema_module.Buffers,
    /// Each character's tones so far, `tones_per_character_max` a character, and their
    /// counts; a count past the limit, once it is told.
    tones: []StringId,
    tones_counts: []u32,
    languages: []languages.Code,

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
        buffers.entries = carver.take(u32, story_tree.declarations_max(imported));
        const files = imported.listing.files;
        const tags = story_data.find_file(files, story_tags.path);
        const tags_bytes: u32 = if (tags) |index| @intCast(files[index].bytes.len) else 0;
        buffers.tags = story_data.carve_schema(carver, tags_bytes);
        const tones = limits.characters_max * limits.tones_per_character_max;
        buffers.tones = carver.take(StringId, tones);
        buffers.tones_counts = carver.take(u32, limits.characters_max);
        buffers.languages = carver.take(languages.Code, limits.languages_max);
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
    resolved: *const Resolved,
    sink: *Sink,

    fn cast(checking: *const Checking) story_cast.Checking {
        return .{
            .imported = checking.imported,
            .tree = checking.tree,
            .resolved = checking.resolved,
            .sink = checking.sink,
        };
    }
};

/// Reads and checks the story's tool files in `memory`, `memory_bytes` long; the speakers of
/// spoken lines as `resolved` resolved them in `tree`.
pub fn check(
    imported: *const Imported,
    tree: *const Tree,
    resolved: *const Resolved,
    memory: []align(memory_carver.alignment_max) u8,
    sink: *Sink,
) Tools {
    assert(memory.len >= memory_bytes(imported));
    assert(tree.declarations.len <= story_tree.declarations_max(imported));
    const checking: *const Checking = &.{
        .imported = imported,
        .tree = tree,
        .resolved = resolved,
        .sink = sink,
    };
    var carver: Carver = .init(memory);
    const buffers: Buffers = .carve(&carver, imported);
    const entries = buffers.entries[0..tree.declarations.len];
    @memset(entries, none);
    var tools: Tools = .{};
    for (story_templates.all, buffers.files) |template, file_buffers| {
        const document = story_data.find_file(imported.listing.files, template.path) orelse
            continue;
        const is_manifest = std.mem.eql(u8, template.path, story_templates.manifest.path);
        const is_cast = std.mem.eql(u8, template.path, story_templates.cast.path);
        if (is_manifest) tools.source = null;
        const read = read_tool(checking, template, document, file_buffers) orelse continue;
        const fits = check_template(checking, template, &read, buffers.template);
        for (read.found.list()) |name| {
            const kind: unit_module.DeclarationKind = switch (name.kind) {
                .area => .area,
                .character => .character,
                .declared, .used, .plural, .template => continue,
            };
            const file = imported.listing.files[document];
            const found = story_references.follow(imported, tree, sink, file, &read, name, kind);
            if (is_manifest and kind == .area) tools.start = found orelse none;
            // The cast's keys: each entry, by its character.
            if (is_cast and found != null) entries[found.?] = name.node;
        }
        if (fits and is_manifest) {
            const total_before = sink.total();
            tools.languages = check_languages(checking, &read, buffers.languages);
            if (sink.total() == total_before) tools.source = source_of(tools.languages);
        }
        // The manifest is read first, so the cast's plurals have their language.
        if (tools.source) |source| {
            story_plurals.check_read(imported.listing.files[document], &read, source, sink);
        }
        if (!fits) continue;
        if (is_manifest) {
            check_option_length(checking, &read);
        } else if (is_cast) {
            story_cast.check(&checking.cast(), &read, entries);
        }
    }
    check_tags(checking, buffers.tags);
    check_character_tones(checking, buffers);
    if (tools.start == none) tools.start = first_area(imported, tree);
    assert(tools.start == none or tree.declarations[tools.start].kind == .area);
    return tools;
}

/// The tag schema, if the story has one, against every tag.
fn check_tags(checking: *const Checking, buffers: schema_module.Buffers) void {
    const files = checking.imported.listing.files;
    const index = story_data.find_file(files, story_tags.path) orelse return;
    const file = files[index];
    assert(file.kind == .schema);
    var diagnostic: kreate_data.Diagnostic = .{};
    const parsed = schema_module.parse(file.bytes, buffers, file.path, false, &diagnostic);
    const schema = parsed catch |failure| {
        _ = story_data.fail(checking.sink, file, &diagnostic, failure);
        return;
    };
    story_tags.check(checking.imported, &schema, checking.sink);
}

/// The first area of the story's root script, `story.krt` or the single file, if it has one.
fn first_area(imported: *const Imported, tree: *const Tree) u32 {
    const files = imported.listing.files;
    const root: u32 = switch (imported.listing.shape) {
        .folder => story_data.find_file(files, "story.krt") orelse
            story_data.find_file(files, "story.kreate").?,
        .single_file => for (files, 0..) |file, index| {
            if (file.kind == .script) break @intCast(index);
        } else unreachable,
    };
    assert(files[root].kind == .script);
    for (tree.declarations, 0..) |declaration, index| {
        if (declaration.kind == .area and declaration.file == root) return @intCast(index);
    }
    return none;
}

/// The value of the manifest's field `name`, if it gives one.
fn manifest_field(document: *const document_module.Document, name: []const u8) ?u32 {
    const root = document.node(document_module.Document.root);
    assert(root.tag == .@"struct");
    var child = root.first_child;
    var steps: u32 = 0;
    while (child != document_module.none) : (child = document.node(child).next_sibling) {
        assert(steps < document.nodes.len);
        steps += 1;
        if (std.mem.eql(u8, document.name(child), name)) return document.value(child);
    }
    return null;
}

/// The manifest's languages, in `buffer`: at most `languages_max` (§13.1), each one kreate has
/// the data of (§10.5), and none twice.
fn check_languages(
    checking: *const Checking,
    read: *const Read,
    buffer: []languages.Code,
) []const languages.Code {
    assert(buffer.len == limits.languages_max);
    const document = &read.document;
    const value = manifest_field(document, "languages") orelse return &.{};
    const node = document.node(value);
    assert(node.tag == .array);
    if (node.child_count > buffer.len) {
        const place = story_data.place_of(document.source, node.start);
        const message = "a story ships at most 64 languages";
        checking.sink.add(story_templates.manifest.path, .limit, place, message);
        return &.{};
    }
    var count: u32 = 0;
    var child = node.first_child;
    for (0..node.child_count) |_| {
        if (check_language(checking, document, child, buffer[0..count])) |code| {
            buffer[count] = code;
            count += 1;
        }
        child = document.node(child).next_sibling;
    }
    assert(child == document_module.none);
    return buffer[0..count];
}

/// The source language: the first of the manifest's, or English for a story that names none.
pub fn source_of(codes: []const languages.Code) languages.Language {
    if (codes.len == 0) return .english;
    // The link found it, and so did a load.
    return languages.Language.find(codes[0].text()) catch unreachable;
}

/// The language at `node`, or null for one that is told.
fn check_language(
    checking: *const Checking,
    document: *const document_module.Document,
    node: u32,
    earlier: []const languages.Code,
) ?languages.Code {
    var text_buffer: [limits.text_value_bytes_max]u8 = undefined;
    const found = document.node(node);
    // The check of the document found every string short enough.
    const code = values.decode_string(found.tag, document.text(node), &text_buffer) catch
        unreachable;
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // A code, cut, and a few words fit.
    unit_names.write_quoted(&writer, "", code) catch unreachable;
    const fault = fault: {
        _ = languages.Language.find(code) catch |failure| break :fault switch (failure) {
            error.LanguageMalformed => " is no language code: write one as \"de\" or \"de_AT\"",
            error.LanguageUnknown => " is a language kreate has no plural rules for",
        };
        for (earlier) |*other| {
            if (std.mem.eql(u8, other.text(), code)) break :fault " is there twice";
        }
        return .of(code);
    };
    writer.writeAll(fault) catch unreachable;
    const place = story_data.place_of(document.source, found.start);
    checking.sink.add(story_templates.manifest.path, .tool, place, writer.buffered());
    return null;
}

/// Each character speaks in at most `tones_per_character_max` tones (§13.1), with a cast or
/// without: the first line past them is told.
fn check_character_tones(checking: *const Checking, buffers: Buffers) void {
    const tree = checking.tree;
    // The cast's entries are checked by now: their buffer holds each character's slot.
    const slots = buffers.entries[0..tree.declarations.len];
    @memset(slots, none);
    var characters: u32 = 0;
    const imported = checking.imported;
    for (imported.units, 0..) |unit_image, unit_index| {
        const unit = imported.unit(@intCast(unit_index));
        for (unit.tables.messages) |message| {
            if (message.speaker.is_none() or message.tone == unit_strings.empty) continue;
            const reference = message.speaker.to_int();
            const speaker = checking.resolved.resolution(@intCast(unit_index), reference);
            if (speaker.kind != .declaration) continue;
            if (tree.declarations[speaker.index].kind != .character) continue;
            if (slots[speaker.index] == none) {
                // More characters than the limit are the tree's to tell.
                if (characters == limits.characters_max) continue;
                slots[speaker.index] = characters;
                buffers.tones_counts[characters] = 0;
                characters += 1;
            }
            const slot = slots[speaker.index];
            const tone = tree.story_string(@intCast(unit_index), message.tone);
            const count = buffers.tones_counts[slot];
            const tones = buffers.tones[slot * limits.tones_per_character_max ..][0..@min(
                count,
                limits.tones_per_character_max,
            )];
            if (std.mem.indexOfScalar(StringId, tones, tone) != null) continue;
            if (count > limits.tones_per_character_max) continue;
            buffers.tones_counts[slot] = count + 1;
            if (count < limits.tones_per_character_max) {
                buffers.tones[slot * limits.tones_per_character_max + count] = tone;
                continue;
            }
            const position = unit.position(message.position);
            const place: Place = .{ .line = position.line, .column = position.column };
            const path = imported.listing.files[unit_image.file].path;
            report_tones(checking, path, place, speaker.index);
        }
    }
}

/// `'hollis' speaks in more than 16 tones`, at the line with the first past them.
fn report_tones(checking: *const Checking, path: []const u8, place: Place, character: u32) void {
    const tree = checking.tree;
    assert(tree.declarations[character].kind == .character);
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // A name, cut, and a few words fit.
    unit_names.write_quoted(&writer, "", tree.strings.get(tree.declarations[character].name)) catch
        unreachable;
    writer.print(" speaks in more than {d} tones", .{limits.tones_per_character_max}) catch
        unreachable;
    checking.sink.add(path, .limit, place, writer.buffered());
}

/// The manifest's `option_length_max`, if it gives one, against every option title.
fn check_option_length(checking: *const Checking, read: *const Read) void {
    const document = &read.document;
    const value = manifest_field(document, "option_length_max") orelse return;
    if (document.node(value).tag != .integer) return;
    // A value that read against `?int` parses.
    const parsed = values.parse_integer(document.text(value)).?;
    const length_max: u64 = @intCast(@max(parsed, 0));
    const imported = checking.imported;
    for (imported.units, 0..) |unit_image, unit_index| {
        const unit = imported.unit(@intCast(unit_index));
        const path = imported.listing.files[unit_image.file].path;
        for (unit.tables.options) |option| {
            if (!option.flags.title) continue;
            const length = title_length(&unit, option.title);
            if (length <= length_max) continue;
            const position = unit.position(option.position);
            var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
            const message = std.fmt.bufPrint(&buffer, "a title of {d} code points or more: " ++
                "the manifest allows {d}", .{ length, length_max }) catch unreachable;
            const place: Place = .{ .line = position.line, .column = position.column };
            checking.sink.add(path, .tool, place, message);
        }
    }
}

/// The most code points the title's text prints, its values left out: each form's longest
/// choice.
fn title_length(unit: *const Unit, message: u32) u64 {
    const pieces = unit.tables.message_pieces;
    const range = unit.tables.messages[message].pieces;
    // Each open value or form: the length before it, and its longest choice so far.
    var saved: [limits.inline_nesting_max + 1]u64 = undefined;
    var longest: [limits.inline_nesting_max + 1]u64 = undefined;
    var depth: u32 = 0;
    var length: u64 = 0;
    for (pieces[range.start..][0..range.count]) |piece| {
        switch (piece.kind_of()) {
            .text => {
                const text = unit.strings.get(piece.text);
                // A unit holds valid UTF-8 only.
                length += std.unicode.utf8CountCodepoints(text) catch unreachable;
            },
            .value, .form_if, .form_builtin => {
                assert(depth < saved.len);
                saved[depth] = length;
                longest[depth] = 0;
                depth += 1;
                length = 0;
            },
            .separator => {
                assert(depth > 0);
                longest[depth - 1] = @max(longest[depth - 1], length);
                length = 0;
            },
            .close => {
                assert(depth > 0);
                depth -= 1;
                length = saved[depth] + @max(longest[depth], length);
            },
            .glue => {},
            // A unit that links has no broken piece.
            .broken => unreachable,
        }
    }
    assert(depth == 0);
    return length;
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

/// Whether the schema of `read` holds every field of the template, of the same type and
/// marker: else the diagnostics say where not.
fn check_template(
    checking: *const Checking,
    template: Template,
    read: *const Read,
    buffers: schema_module.Buffers,
) bool {
    var diagnostic: kreate_data.Diagnostic = .{};
    // kreate's own templates parse.
    const expected = schema_module.parse(template.schema, buffers, "", true, &diagnostic) catch
        unreachable;
    const schema = &read.schema;
    const path = schema_path_of(checking, template);
    const total_before = checking.sink.total();
    if (!same_marker(expected.root_marker, schema.root_marker)) {
        report_root(checking, path, &expected);
        return false;
    }
    for (schema.members) |member| {
        if (member.marker.kind != .template) continue;
        const place = story_data.place_of(schema.source, member.marker.start);
        const message = "a text template stands in a data file, not in a tool file";
        checking.sink.add(path, .tool, place, message);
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
    return checking.sink.total() == total_before;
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
    const same_range = a.range.first == b.range.first and a.range.last == b.range.last;
    if (a.kind != b.kind or a.limit != b.limit or !same_range) return false;
    return std.mem.eql(u8, a.name, b.name);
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
    const range = marker.range;
    if (marker.kind == .range) {
        writer.print(" {d} {d}", .{ range.first, range.last }) catch unreachable;
    }
    writer.writeAll("'") catch unreachable;
}
