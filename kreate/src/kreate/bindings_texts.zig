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
        /// `key` may be any item of its enum, a struct's is a literal, as for `Bound.text`.
        pub fn render(
            texts: *const Self,
            comptime file: names.data_file,
            key: anytype,
            comptime field: @EnumLiteral(),
            slots: SlotsOf(names.data[@backingInt(file)], @tagName(field)),
            rendered: *Rendered,
        ) texts_module.Error!void {
            const named = names.data[@backingInt(file)];
            const name = @tagName(field);
            const entry = key_of(named, key, name);
            const given = slots_of(slots);
            // `init` found the file.
            const index = bindings_data.find_file(texts.named.linked, named.path).?;
            return texts.named.render_entry(index, entry, name, &given, rendered);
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

/// The struct of the slots of the text template `field`, in any entry of `file`.
fn SlotsOf(comptime file: File, comptime field: []const u8) type {
    comptime {
        var Found: ?type = null;
        for (bindings_data.entry_types(file.type)) |Entry| {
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

/// The entry `key`'s name: an item of the keyed map's enum, or a struct's field, as a literal,
/// whose type has the template.
fn key_of(comptime file: File, key: anytype, comptime field: []const u8) []const u8 {
    if (comptime bindings_data.is_keyed(file.type)) {
        const item: file.type.Key = key;
        return @tagName(item);
    }
    const name = @tagName(key);
    if (comptime template_of(file, @FieldType(file.type, name), field) == null) {
        @compileError(file.path ++ "." ++ name ++ "." ++ field ++ " is no text template");
    }
    return name;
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
            // An item slot may always be null, as its schema can't say so (§3.6.11).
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
        inline for (file.templates) |template| {
            if (template.type != Entry) continue;
            const entry = if (is_keyed)
                entry_of_map(schema)
            else
                entry_of_struct(schema, @typeInfo(file.type).@"struct".field_names[place]);
            const shapes = comptime shapes_of(names, template.slots);
            if (!has_template(schema, entry, template.field, shapes)) {
                const start = if (entry == none) 0 else schema.declarations[entry].name_start;
                diagnostic.set(path, schema.source, start, "the bindings render its '{s}', a " ++
                    "text template with other slots", .{template.field});
                return error.BindingsDiffer;
            }
        }
    }
}

/// The struct that a keyed map's entries are, or `none`.
fn entry_of_map(schema: *const Schema) u32 {
    const root = schema.types[schema.root_type];
    if (root.tag != .map) return none;
    const entry = schema.types[root.child];
    return if (entry.tag == .named) entry.child else none;
}

/// The struct that the root struct's field `name` is, or `none`.
fn entry_of_struct(schema: *const Schema, name: []const u8) u32 {
    const root = schema.types[schema.root_type];
    if (root.tag != .named) return none;
    const member = schema.find_member(root.child, name) orelse return none;
    const entry = schema.types[schema.members[member].type];
    return if (entry.tag == .named) entry.child else none;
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
        if (found.tag != shape.tag or found.optional != shape.optional) return false;
        if (found.tag == .any and !std.mem.eql(u8, member.marker.name, shape.enum_name)) {
            return false;
        }
    }
    return true;
}
