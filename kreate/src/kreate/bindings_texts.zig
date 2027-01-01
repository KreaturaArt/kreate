//! A linked story's text templates for a Zig core (spec §11.3.3), rendered by the bindings'
//! names: `texts.render(.cards, .owl, .rules, .{ .damage = 6, … }, &rendered)`, whose slots
//! are the struct `kreate bind --zig` wrote from the template's own. A slot that the schema
//! renames, drops or adds then fails the core's build at the call.

const std = @import("std");
const assert = std.debug.assert;
const kreate_data = @import("kreate_data");
const limits = @import("core").limits;
const compiler = @import("compiler");
const bindings = @import("bindings.zig");
const bindings_data = @import("bindings_data.zig");
const texts_module = @import("texts.zig");

const memory_carver = compiler.memory_carver;
const pack_image = compiler.pack_image;
const Carver = memory_carver.Carver;
const Diagnostic = kreate_data.Diagnostic;
const File = bindings_data.File;
const Linked = compiler.story_linked.Linked;
const Names = bindings.Names;
const Rendered = texts_module.Rendered;
const Schema = kreate_data.schema.Schema;
const Slot = texts_module.Slot;
const TypeTag = kreate_data.schema.TypeTag;
const none = kreate_data.schema.none;

/// The texts of a story that the bindings `names` name, with no story running: for a menu, a
/// test or a server. A running story's own are `Bound.texts`.
pub fn Texts(comptime names: Names) type {
    return struct {
        const Self = @This();

        /// The same texts by their paths, for a template that isn't an entry's of its file's
        /// top level.
        named: texts_module.Texts,

        /// The texts of `linked`, which stays as long as they do. A story whose items, or
        /// whose templates' slots, aren't the bindings' is refused.
        pub fn init(linked: *const Linked) error{BindingsDiffer}!Self {
            try bindings.check_items(names, linked);
            var diagnostic: Diagnostic = .{};
            inline for (names.data) |file| {
                const index = bindings_data.find_file(linked, file.path) orelse
                    return error.BindingsDiffer;
                try check(names, file, linked, index, &diagnostic);
            }
            return .{ .named = .init(linked) };
        }

        pub const LanguageError = pack_image.Fault || error{
            /// The bindings embed no pack of the language: a dev build gives its own to
            /// `named.set_language`.
            PackMissing,
        };

        /// The bytes of memory that `set_language` needs, for any of the embedded packs.
        pub fn language_memory_bytes(texts: *const Self) u64 {
            var bytes_max: u64 = 0;
            for (comptime std.enums.values(names.language)) |language| {
                const bytes = pack_bytes(language) orelse continue;
                bytes_max = @max(bytes_max, memory_bytes_of(texts.named.linked, bytes));
            }
            return bytes_max;
        }

        /// Renders in `language` from now on, at any time: these texts' alone, and no story's.
        /// Its pack is loaded into `memory`, `language_memory_bytes()` long, which is theirs
        /// until they get another language; the source language needs none. A pack that is
        /// damaged leaves them in the source language.
        pub fn set_language(
            texts: *Self,
            language: names.language,
            memory: []align(memory_carver.alignment_max) u8,
        ) LanguageError!void {
            // The memory may hold the pack before.
            texts.named.language = .{ .pack = null };
            const source: names.language = @fromBackingInt(0);
            if (language == source) return;
            const bytes = pack_bytes(language) orelse return error.PackMissing;
            const linked = texts.named.linked;
            var carver: Carver = .init(memory);
            const pack = &carver.take(pack_image.Pack, 1)[0];
            const size = try pack_image.load_memory_bytes(linked, bytes);
            pack.* = try pack_image.load(linked, bytes, carver.take_aligned_bytes(size));
            // The load checked whose pack it is.
            texts.named.language = .{ .pack = pack };
        }

        fn pack_bytes(language: names.language) ?[]const u8 {
            switch (language) {
                inline else => |own| {
                    const code = @tagName(own);
                    return if (@hasDecl(names.packs, code)) @field(names.packs, code) else null;
                },
            }
        }

        /// Renders the text template `field` of the entry `key` of a data file: a keyed map's
        /// `key` may be any item of its enum, a struct's is a literal, and an entry of a map in
        /// a field is `.{ .cards, .owl }`, as for `Bound.text`.
        pub fn render(
            texts: *const Self,
            comptime file: names.data_file,
            key: anytype,
            comptime field: @EnumLiteral(),
            slots: SlotsOf(names.data[@backingInt(file)], @TypeOf(key), @tagName(field)),
            rendered: *Rendered,
        ) texts_module.Error!void {
            const named = names.data[@backingInt(file)];
            const name = @tagName(field);
            const entry = entry_of(named, key, name);
            const given = slots_of(slots);
            // `init` found the file.
            const index = bindings_data.find_file(texts.named.linked, named.path).?;
            return texts.named.render_entry(index, entry.map, entry.key, name, &given, rendered);
        }
    };
}

/// The memory of the pack `bytes` of `linked`; none for one that a load refuses.
fn memory_bytes_of(linked: *const Linked, bytes: []const u8) u64 {
    const size = pack_image.load_memory_bytes(linked, bytes) catch 0;
    var carver: Carver = .counting_only;
    _ = carver.take(pack_image.Pack, 1);
    _ = carver.take_aligned_bytes(size);
    assert(carver.used > size);
    return carver.used;
}

/// The struct of the slots of the text template `field`, in any entry of `file` that a `Key`
/// may name.
fn SlotsOf(comptime file: File, comptime Key: type, comptime field: []const u8) type {
    comptime {
        var Found: ?type = null;
        for (bindings_data.types_at(file, Key)) |Entry| {
            const template = template_of(file, Entry, field) orelse continue;
            if (Found != null and Found != template.slots) @compileError("the entries of the " ++
                "data file '" ++ file.path ++ "' have a '" ++ field ++ "' with other slots " ++
                "each: render it by its path");
            Found = template.slots;
        }
        return Found orelse @compileError("no entry of the data file '" ++ file.path ++
            "' has a field '" ++ field ++ "' marked 'kreate: template'");
    }
}

fn template_of(
    comptime file: File,
    comptime Entry: type,
    comptime field: []const u8,
) ?bindings_data.Template {
    comptime {
        for (file.templates) |template| {
            if (template.type == Entry and std.mem.eql(u8, template.field, field)) return template;
        }
        return null;
    }
}

/// Where the entry `key` is, whose type has the template.
fn entry_of(
    comptime file: File,
    key: anytype,
    comptime field: []const u8,
) bindings_data.EntryPlace {
    if (comptime @typeInfo(@TypeOf(key)) == .enum_literal and !bindings_data.is_keyed(file.type)) {
        const name = @tagName(key);
        if (comptime template_of(file, @FieldType(file.type, name), field) == null) {
            @compileError(file.path ++ "." ++ name ++ "." ++ field ++ " is no text template");
        }
    }
    return bindings_data.place_of(file, key);
}

/// `slots` by name, as `kreate.Texts` takes them.
fn slots_of(slots: anytype) [@typeInfo(@TypeOf(slots)).@"struct".field_names.len]Slot {
    const field_names = @typeInfo(@TypeOf(slots)).@"struct".field_names;
    var given: [field_names.len]Slot = undefined;
    inline for (field_names, &given) |name, *slot| {
        slot.* = .{ .name = name, .value = value_of(@field(slots, name)) };
    }
    return given;
}

fn value_of(value: anytype) Slot.Value {
    const is_optional = @typeInfo(@TypeOf(value)) == .optional;
    const present = if (is_optional) value orelse return .null else value;
    return switch (@TypeOf(present)) {
        bool => .{ .truth = present },
        i32 => .{ .whole = present },
        f32 => .{ .decimal = present },
        []const u8 => .{ .text = present },
        else => .{ .item = @tagName(present) },
    };
}

/// A slot as its Zig type has it, without the type.
const Shape = struct {
    name: []const u8,
    tag: TypeTag,
    optional: bool,
    /// The enum of an item slot.
    enum_name: []const u8 = "",
};

fn shapes_of(comptime names: Names, comptime Slots: type) []const Shape {
    comptime {
        const info = @typeInfo(Slots).@"struct";
        var shapes: [info.field_names.len]Shape = undefined;
        for (info.field_names, info.field_types, &shapes) |name, T, *shape| {
            const optional = @typeInfo(T) == .optional;
            const Own = if (optional) @typeInfo(T).optional.child else T;
            shape.* = .{ .name = name, .optional = optional, .tag = switch (Own) {
                bool => .bool,
                i32 => .int,
                f32 => .float,
                []const u8 => .bytes,
                else => .any,
            } };
            if (shape.tag != .any) continue;
            // An item slot may always be null, `any` as `?any` (§3.6.11).
            shape.optional = false;
            for (names.enums) |declared| {
                if (declared.type == Own) shape.enum_name = declared.name;
            }
        }
        const kept = shapes;
        return &kept;
    }
}

/// Refuses a story in whose data file `index`, `file`, an entry's text template that the
/// bindings render isn't there, or has other slots.
pub fn check(
    comptime names: Names,
    comptime file: File,
    linked: *const Linked,
    index: u32,
    diagnostic: *Diagnostic,
) error{BindingsDiffer}!void {
    const schema = &linked.documents.reads[index].?.schema;
    const path = linked.files[linked.tree.data_files[index].schema].path;
    const is_keyed = comptime bindings_data.is_keyed(file.type);
    inline for (comptime bindings_data.entry_types(file.type), 0..) |Entry, place| {
        const the_type = if (is_keyed)
            value_type(schema, schema.root_type)
        else
            field_type(schema, @typeInfo(file.type).@"struct".field_names[place]);
        const at: At = .{ .schema = schema, .path = path, .type = the_type };
        try check_entry(names, file, Entry, at, diagnostic);
        // The entries of a map that the root's field holds.
        if (comptime is_keyed or !bindings_data.is_keyed(Entry)) continue;
        const inner: At = .{ .schema = schema, .path = path, .type = value_type(schema, the_type) };
        try check_entry(names, file, Entry.Value, inner, diagnostic);
    }
}

/// An entry's type in a schema, or `none`.
const At = struct { schema: *const Schema, path: []const u8, type: u32 };

/// Refuses an entry `at`, an `Entry` of the bindings, that has not the text templates they
/// render, or not with their slots.
fn check_entry(
    comptime names: Names,
    comptime file: File,
    comptime Entry: type,
    at: At,
    diagnostic: *Diagnostic,
) error{BindingsDiffer}!void {
    const schema = at.schema;
    inline for (file.templates) |template| {
        if (template.type != Entry) continue;
        const entry = struct_of(schema, at.type);
        const shapes = comptime shapes_of(names, template.slots);
        if (!has_template(schema, entry, template.field, shapes)) {
            const start = if (entry == none) 0 else schema.declarations[entry].name_start;
            diagnostic.set(at.path, schema.source, start, "the bindings render its '{s}', a " ++
                "text template with other slots", .{template.field});
            return error.BindingsDiffer;
        }
    }
}

/// The type of the values of the map that `the_type` is, or `none`.
fn value_type(schema: *const Schema, the_type: u32) u32 {
    if (the_type == none or schema.types[the_type].tag != .map) return none;
    return schema.types[the_type].child;
}

/// The type of the root struct's field `name`, or `none`.
fn field_type(schema: *const Schema, name: []const u8) u32 {
    const root = schema.types[schema.root_type];
    if (root.tag != .named) return none;
    const member = schema.find_member(root.child, name) orelse return none;
    return schema.members[member].type;
}

/// The declaration that `the_type` names, or `none`.
fn struct_of(schema: *const Schema, the_type: u32) u32 {
    if (the_type == none) return none;
    const found = schema.types[the_type];
    return if (found.tag == .named) found.child else none;
}

/// Whether the entry has the text template `field`, with the slots `shapes`, in any order.
fn has_template(schema: *const Schema, entry: u32, field: []const u8, shapes: []const Shape) bool {
    assert(shapes.len <= limits.text_template_slots_max);
    if (entry == none or schema.declarations[entry].kind != .@"struct") return false;
    const template = schema.find_member(entry, field) orelse return false;
    const marker = schema.members[template].marker;
    if (marker.kind != .template) return false;
    if (schema.members_of(marker.slots).len != shapes.len) return false;
    for (shapes) |shape| {
        const slot = schema.find_member(marker.slots, shape.name) orelse return false;
        const member = schema.members[slot];
        const found = schema.types[member.type];
        if (found.tag != shape.tag) return false;
        if (found.tag != .any and found.optional != shape.optional) return false;
        if (found.tag == .any and !std.mem.eql(u8, member.marker.name, shape.enum_name)) {
            return false;
        }
    }
    return true;
}
