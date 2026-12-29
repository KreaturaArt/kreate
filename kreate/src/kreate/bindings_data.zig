//! A story's data for a Zig core (spec §11.3.3, §11.3.4.1, M5.1.7): each data file decoded
//! into the type its bindings generate from its schema, from the document the linked story
//! holds, so the core and the story read the same bytes. The strings and lists the values
//! hold stand in the story's block of memory, sized at init (`memory_bytes`).

const std = @import("std");
const assert = std.debug.assert;
const kreate_data = @import("kreate_data");
const compiler = @import("compiler");
const bindings = @import("bindings.zig");

const Carver = compiler.memory_carver.Carver;
const Linked = compiler.story_linked.Linked;
const Names = bindings.Names;
const Diagnostic = kreate_data.Diagnostic;

/// A data file: its path in the story, its generated type, and the fields its schema marks
/// `kreate: text`.
pub const File = struct { path: []const u8, type: type, texts: []const Text = &.{} };

/// A marked text: the generated struct it stands in, and its field.
pub const Text = struct { type: type, field: []const u8 };

/// Every data file's value, in `names.data`'s order.
pub fn Values(comptime names: Names) type {
    comptime {
        var types: [names.data.len]type = undefined;
        for (names.data, &types) |file, *T| T.* = file.type;
        return @Tuple(&types);
    }
}

/// Cuts the values and each data file's memory from `carver`, and decodes the files into
/// them; a counting carver only counts. A story without one of the files, or whose schema no
/// longer fits, isn't the bindings' own: then `diagnostic` says what differs, where a schema
/// or a document does.
pub fn read(
    comptime names: Names,
    linked: *const Linked,
    carver: *Carver,
    diagnostic: *Diagnostic,
) error{BindingsDiffer}!*const Values(names) {
    // A story without data has values of no bytes, which need no place.
    const nowhere = struct {
        var values: Values(names) = undefined;
    };
    var values = &nowhere.values;
    if (@sizeOf(Values(names)) > 0) {
        const block = carver.take(Values(names), 1);
        assert(block.len == @intFromBool(!carver.counting));
        if (!carver.counting) values = &block[0];
    }
    inline for (names.data, 0..) |file, place| {
        const index = find_file(linked, file.path) orelse return error.BindingsDiffer;
        const data_file = linked.tree.data_files[index];
        // A linked story's data files all read.
        const found = &linked.documents.reads[index].?;
        const bytes = kreate_data.output_bytes_max(file.type, &found.document);
        const output = carver.take_aligned_bytes(bytes);
        if (!carver.counting) {
            values[place] = kreate_data.decode_checked(file.type, .{
                .document_path = linked.files[data_file.document].path,
                .document = &found.document,
                .schema_path = linked.files[data_file.schema].path,
                .schema = &found.schema,
            }, output, diagnostic) catch |failure| switch (failure) {
                error.TypeMismatch, error.DocumentInvalid => return error.BindingsDiffer,
                // The output is as long as the document takes, and nothing is read again.
                error.OutputBufferFull,
                error.NodeBufferFull,
                error.SchemaBufferFull,
                error.SchemaInvalid,
                => unreachable,
            };
        }
    }
    return values;
}

fn find_file(linked: *const Linked, path: []const u8) ?u32 {
    const target = compiler.story_resolve.find_path(&linked.tree, path) orelse return null;
    if (target.kind != .data_file) return null;
    assert(target.index < linked.documents.reads.len);
    return target.index;
}

/// What a marked text of `file` in the field `field` reads as: optional where its schema's
/// field is, in any entry.
pub fn TextOf(comptime file: File, comptime field: []const u8) type {
    comptime {
        var found = false;
        var optional = false;
        for (entry_types(file.type)) |Entry| {
            if (!is_marked(file, Entry, field)) continue;
            found = true;
            if (@FieldType(Entry, field) != []const u8) optional = true;
        }
        if (!found) @compileError("no entry of the data file '" ++ file.path ++
            "' has a field '" ++ field ++ "' marked 'kreate: text'");
        return if (optional) ?[]const u8 else []const u8;
    }
}

/// The types of the root's entries: a keyed map's one, or each of a struct's fields'.
fn entry_types(comptime Root: type) []const type {
    comptime {
        if (@typeInfo(Root) != .@"struct") return &.{};
        if (is_keyed(Root)) return &.{Root.Value};
        return @typeInfo(Root).@"struct".field_types;
    }
}

fn is_keyed(comptime Root: type) bool {
    if (!@hasDecl(Root, "Key") or !@hasDecl(Root, "Value")) return false;
    return Root == std.EnumArray(Root.Key, Root.Value);
}

fn is_marked(comptime file: File, comptime Entry: type, comptime field: []const u8) bool {
    comptime {
        for (file.texts) |text| {
            if (text.type == Entry and std.mem.eql(u8, text.field, field)) return true;
        }
        return false;
    }
}

/// The marked text `field` of the entry `key` of `file`'s value `root`: `key` an item of a
/// keyed map's enum, or a struct's field as a literal.
pub fn text_of(
    comptime file: File,
    root: *const file.type,
    key: anytype,
    comptime field: []const u8,
) TextOf(file, field) {
    if (comptime is_keyed(file.type)) return @field(root.getPtrConst(key), field);
    const name = @tagName(key);
    const Entry = @FieldType(file.type, name);
    if (comptime !is_marked(file, Entry, field)) {
        @compileError(file.path ++ "." ++ name ++ "." ++ field ++ " is no marked text");
    }
    return @field(@field(root, name), field);
}
