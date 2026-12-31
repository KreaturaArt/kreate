//! A story's data for a Zig core (spec §11.3.3, §11.3.4.1, M5.1.7): each data file decoded
//! into the type its bindings generate from its schema, from the document the linked story
//! holds, so the core and the story read the same bytes. The strings and lists the values
//! hold stand in the story's block of memory, sized at init (`memory_bytes`).

const std = @import("std");
const assert = std.debug.assert;
const kreate_data = @import("kreate_data");
const limits = @import("core").limits;
const compiler = @import("compiler");
const bindings = @import("bindings.zig");
const bindings_texts = @import("bindings_texts.zig");

const Carver = compiler.memory_carver.Carver;
const Linked = compiler.story_linked.Linked;
const Names = bindings.Names;
const Diagnostic = kreate_data.Diagnostic;
const Document = kreate_data.document.Document;

/// A data file: its path in the story, its generated type, and the fields its schema marks
/// `kreate: text` and `kreate: template`.
pub const File = struct {
    path: []const u8,
    type: type,
    texts: []const Text = &.{},
    templates: []const Template = &.{},
};

/// A marked text: the generated struct it stands in, and its field.
pub const Text = struct { type: type, field: []const u8 };

/// A text template: the generated struct it stands in, its field, and the struct of its slots.
pub const Template = struct { type: type, field: []const u8, slots: type };

/// Every data file's value, in `names.data`'s order.
pub fn Values(comptime names: Names) type {
    comptime {
        var types: [names.data.len]type = undefined;
        for (names.data, &types) |file, *T| T.* = file.type;
        return @Tuple(&types);
    }
}

/// Each data file's value as the story reads it now, in `names.data`'s order: a shipped one,
/// or a replacement's (spec §3.6.9), in that one's memory.
pub fn Pointers(comptime names: Names) type {
    comptime {
        var types: [names.data.len]type = undefined;
        for (names.data, &types) |file, *T| T.* = *const file.type;
        return @Tuple(&types);
    }
}

pub fn pointers_to(comptime names: Names, values: *const Values(names)) Pointers(names) {
    var pointers: Pointers(names) = undefined;
    inline for (0..names.data.len) |place| pointers[place] = &values[place];
    return pointers;
}

/// Cuts the values and each data file's memory from `carver`, and decodes the files into
/// them; a counting carver only counts, but refuses what a decode would. A story without one of
/// the files, or whose schema no longer fits, isn't the bindings' own: then `diagnostic` says
/// what differs, where a schema or a document does.
pub fn read(
    comptime names: Names,
    linked: *const Linked,
    carver: *Carver,
    diagnostic: *Diagnostic,
) error{BindingsDiffer}!*const Values(names) {
    const values = take_one(Values(names), carver);
    inline for (names.data, 0..) |file, place| {
        const index = find_file(linked, file.path) orelse return error.BindingsDiffer;
        // A linked story's data files all read.
        const document = &linked.documents.reads[index].?.document;
        try bindings_texts.check(names, file, linked, index, diagnostic);
        const output = carver.take_aligned_bytes(
            kreate_data.output_bytes_max(file.type, document),
        );
        if (carver.counting) {
            try check(names, file, linked, index, diagnostic);
        } else {
            values[place] = try decode(file, linked, index, document, output, diagnostic);
        }
    }
    return values;
}

/// Refuses what `decode` would of the data file `index`, whose document and enums are the
/// story's own and whose enums are the bindings': another type, or an area they don't have.
fn check(
    comptime names: Names,
    comptime file: File,
    linked: *const Linked,
    index: u32,
    diagnostic: *Diagnostic,
) error{BindingsDiffer}!void {
    const data_file = linked.tree.data_files[index];
    const read_before = &linked.documents.reads[index].?;
    const schema_path = linked.files[data_file.schema].path;
    kreate_data.agree(file.type, &read_before.schema, &.{}, schema_path, diagnostic) catch
        return error.BindingsDiffer;
    for (read_before.found.list()) |*name| {
        if (name.kind != .area) continue;
        var buffer: [limits.text_value_bytes_max]u8 = undefined;
        const document = &read_before.document;
        const path = name.path_text(document, &buffer);
        if (std.meta.stringToEnum(names.area, path) != null) continue;
        const start = document.node(name.node).start;
        diagnostic.set(linked.files[data_file.document].path, document.source, start, "the " ++
            "bindings have no area '{s}'", .{path});
        return error.BindingsDiffer;
    }
}

/// As `read`, one data file's value, from `document`, which replaces its own.
pub fn read_replacement(
    comptime file: File,
    linked: *const Linked,
    document: *const Document,
    carver: *Carver,
    diagnostic: *Diagnostic,
) error{BindingsDiffer}!*const file.type {
    const value = take_one(file.type, carver);
    const index = find_file(linked, file.path) orelse return error.BindingsDiffer;
    const output = carver.take_aligned_bytes(kreate_data.output_bytes_max(file.type, document));
    if (!carver.counting) {
        value.* = try decode(file, linked, index, document, output, diagnostic);
    }
    return value;
}

/// The bytes `read_replacement` takes at most for the document that `source` spells.
pub fn replacement_bytes_max(comptime file: File, source: []const u8) u64 {
    var carver: Carver = .counting_only;
    _ = take_one(file.type, &carver);
    _ = carver.take_aligned_bytes(kreate_data.output_bytes_max_of_source(file.type, source));
    return carver.used;
}

/// A place for a `T` from `carver`. A value of no bytes, such as a story's without data,
/// needs none.
fn take_one(comptime T: type, carver: *Carver) *T {
    const nowhere = struct {
        var value: T = undefined;
    };
    if (@sizeOf(T) == 0) return &nowhere.value;
    const block = carver.take(T, 1);
    assert(block.len == @intFromBool(!carver.counting));
    return if (carver.counting) &nowhere.value else &block[0];
}

fn decode(
    comptime file: File,
    linked: *const Linked,
    index: u32,
    document: *const Document,
    output: []u8,
    diagnostic: *Diagnostic,
) error{BindingsDiffer}!file.type {
    const data_file = linked.tree.data_files[index];
    return kreate_data.decode_checked(file.type, .{
        .document_path = linked.files[data_file.document].path,
        .document = document,
        .schema_path = linked.files[data_file.schema].path,
        .schema = &linked.documents.reads[index].?.schema,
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

pub fn find_file(linked: *const Linked, path: []const u8) ?u32 {
    const target = compiler.story_resolve.find_path(&linked.tree, path) orelse return null;
    if (target.kind != .data_file) return null;
    assert(target.index < linked.documents.reads.len);
    return target.index;
}

/// Where a typed read finds its entry: at the top of the file, or in the map that a field of
/// its root struct holds.
pub const EntryPlace = struct {
    /// The root's field, "" for an entry at the top.
    map: []const u8 = "",
    /// An item of a map's enum, or the field of a root that is a struct.
    key: []const u8,
};

/// The field that a `Key` such as `.{ .cards, .strike }`'s names, "" for another key.
fn map_of(comptime Key: type) []const u8 {
    comptime {
        if (@typeInfo(Key) != .@"struct") return "";
        const info = @typeInfo(Key).@"struct";
        const wanted = "a map's entry is `.{ .field, key }`, the field a literal";
        if (info.field_types.len != 2 or info.field_types[0] != @EnumLiteral()) {
            @compileError(wanted);
        }
        const field = info.field_attrs[0].defaultValue(@EnumLiteral()) orelse
            @compileError(wanted);
        return @tagName(field);
    }
}

/// The map that the field `name` of `file`'s root holds, keyed by an enum's items.
fn MapOf(comptime file: File, comptime name: []const u8) type {
    comptime {
        if (@typeInfo(file.type) == .@"struct" and !is_keyed(file.type) and
            @hasField(file.type, name))
        {
            const Map = @FieldType(file.type, name);
            if (is_keyed(Map)) return Map;
        }
        @compileError(file.path ++ "." ++ name ++ " is no map keyed by an enum's items");
    }
}

/// The types of the entries that a `Key` may name: of one map, or any at the file's top.
pub fn types_at(comptime file: File, comptime Key: type) []const type {
    comptime {
        const map = map_of(Key);
        return if (map.len == 0) entry_types(file.type) else &.{MapOf(file, map).Value};
    }
}

/// Where `key` is, whose type is one of `types_at`: an item, a literal, or a pair for an entry
/// of a map in a field, `.{ .cards, .strike }`.
pub fn place_of(comptime file: File, key: anytype) EntryPlace {
    const map = comptime map_of(@TypeOf(key));
    if (map.len > 0) {
        const item: MapOf(file, map).Key = key[1];
        return .{ .map = map, .key = @tagName(item) };
    }
    if (comptime is_keyed(file.type)) {
        const item: file.type.Key = key;
        return .{ .key = @tagName(item) };
    }
    return .{ .key = @tagName(key) };
}

/// What a marked text in the field `field` reads as, of the entries of `file` that a `Key`
/// may name: optional where the schema's field is, in any of them.
pub fn TextOf(comptime file: File, comptime Key: type, comptime field: []const u8) type {
    comptime {
        var found = false;
        var optional = false;
        for (types_at(file, Key)) |Entry| {
            if (!is_marked(file, Entry, field)) continue;
            found = true;
            if (@FieldType(Entry, field) != []const u8) optional = true;
        }
        if (!found) @compileError("no entry of the data file '" ++ file.path ++
            "' has a field '" ++ field ++ "' marked 'kreate: text'" ++ hint_of(file, Key, field));
        return if (optional) ?[]const u8 else []const u8;
    }
}

/// How to name an entry of a map in a field, for a `Key` that names one at the top.
fn hint_of(comptime file: File, comptime Key: type, comptime field: []const u8) []const u8 {
    comptime {
        if (map_of(Key).len > 0 or is_keyed(file.type)) return "";
        if (@typeInfo(file.type) != .@"struct") return "";
        const info = @typeInfo(file.type).@"struct";
        for (info.field_names, info.field_types) |name, Field| {
            if (!is_keyed(Field) or !is_marked(file, Field.Value, field)) continue;
            return ": an entry of its map '" ++ name ++ "' is `.{ ." ++ name ++ ", key }`";
        }
        return "";
    }
}

/// The types of the root's entries: a keyed map's one, or each of a struct's fields'.
pub fn entry_types(comptime Root: type) []const type {
    comptime {
        if (@typeInfo(Root) != .@"struct") return &.{};
        if (is_keyed(Root)) return &.{Root.Value};
        return @typeInfo(Root).@"struct".field_types;
    }
}

pub fn is_keyed(comptime Root: type) bool {
    if (@typeInfo(Root) != .@"struct") return false;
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

/// The marked text `field` of the entry `key` of `file`'s value `root`, as `place_of` takes it.
pub fn text_of(
    comptime file: File,
    root: *const file.type,
    key: anytype,
    comptime field: []const u8,
) TextOf(file, @TypeOf(key), field) {
    const map = comptime map_of(@TypeOf(key));
    if (map.len > 0) return @field(@field(root, map).getPtrConst(key[1]), field);
    if (comptime is_keyed(file.type)) return @field(root.getPtrConst(key), field);
    const name = @tagName(key);
    const Entry = @FieldType(file.type, name);
    if (comptime !is_marked(file, Entry, field)) {
        @compileError(file.path ++ "." ++ name ++ "." ++ field ++ " is no marked text");
    }
    return @field(@field(root, name), field);
}

/// The translation of that text in the language of `env`, whose story is `linked`, or null
/// for one that has none, or is none: a field that is null.
pub fn translation_of(
    comptime file: File,
    env: *const compiler.story_starting.Env,
    linked: *const Linked,
    place: EntryPlace,
    comptime field: []const u8,
) ?[]const u8 {
    if (env.pack == null) return null;
    // `init` found the file.
    const index = find_file(linked, file.path).?;
    const document = &env.documents.reads[index].?.document;
    const story_paths = compiler.story_paths;
    const root = Document.root;
    const entry = if (place.map.len > 0)
        story_paths.entry_value(
            document,
            story_paths.field_value(document, root, place.map),
            place.key,
        )
    else if (comptime is_keyed(file.type))
        story_paths.entry_value(document, root, place.key)
    else
        story_paths.field_value(document, root, place.key);
    const node = story_paths.field_value(document, entry, field);
    if (node == kreate_data.document.none) return null;
    return env.text_translation(index, node);
}
