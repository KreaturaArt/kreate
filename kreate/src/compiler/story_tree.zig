//! The story's declaration tree (spec §3.2), from its imported units (story_import.zig). Each
//! file's folder is a scope, the root the story's own. Each unit's declarations join the tree
//! in file order, its folder-level ones in its folder, so a unit's declaration `d` is the
//! story's `unit_declaration_starts[unit] + d`. The units' string tables merge into one, and
//! `string_map` maps each unit's ids onto it.
//!
//! One table finds a name in its scope: a folder's names and subfolders, a declaration's
//! names, and the story-wide namespace of enums and items (§3.5). Filling it finds a name
//! twice across a folder's files (§13.2.3.1), an item or enum name twice in the story
//! (§13.2.3.4), a folder that clashes with a name of its parent, and the story-wide limits on
//! declarations (§13.1). A unit already found a name twice in its own file.

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("core").limits;
const unit_module = @import("unit.zig");
const unit_strings = @import("unit_strings.zig");
const unit_names = @import("unit_names.zig");
const memory_carver = @import("memory_carver.zig");
const story_import = @import("story_import.zig");
const story_diagnostics = @import("story_diagnostics.zig");
const story_files = @import("story_files.zig");
const story_data = @import("story_data.zig");

const Carver = memory_carver.Carver;
const Sink = story_diagnostics.Sink;
const Place = story_diagnostics.Place;
const StringId = unit_strings.StringId;
const DeclarationKind = unit_module.DeclarationKind;
const Imported = story_import.Imported;

pub const none: u32 = std.math.maxInt(u32);

pub const Folder = struct {
    /// Empty for the root.
    name: StringId,
    /// Its parent folder, or `none` for the root.
    parent: u32,
    /// Its path in the story, a slice of a file's path, or `story_diagnostics.story_path`.
    path: []const u8,
};

pub const Origin = enum(u8) {
    script,
    /// A union marked `kreate: enum` and its cases (spec §3.6.5).
    data_union,
    /// A map marked `kreate: enum NAME` and its keys.
    data_map,
};

pub const Declaration = struct {
    kind: DeclarationKind,
    name: StringId,
    /// The declaration it stands in, before it, or `none` for its folder.
    scope: u32,
    folder: u32,
    /// Its file, in `Imported.listing.files`.
    file: u32,
    /// Its unit, in `Imported.units`, or `none` for data's.
    unit: u32,
    place: Place,
    origin: Origin = .script,
};

/// A `.ziggy` file with its schema beside it (spec §3.6.1): a name of its folder.
pub const DataFile = struct {
    name: StringId,
    folder: u32,
    /// The document's and the schema's files, in `Imported.listing.files`.
    document: u32,
    schema: u32,
    /// Whether its schema and document read and checked: else it said why.
    read: bool = false,
};

/// What a name finds in a scope.
pub const Target = struct {
    kind: enum(u32) { declaration, folder, data_file },
    index: u32,
};

/// A scope a name is found in: a folder, a declaration, or the enums' and items'.
pub const Namespace = enum(u32) {
    items = std.math.maxInt(u32) - 1,
    _,
};

/// An empty slot's namespace.
pub const empty_namespace = std.math.maxInt(u32);

pub const Slot = struct {
    namespace: u32,
    name: StringId,
    target: Target,
};

pub const Tree = struct {
    strings: unit_strings.Strings,
    /// The slots that index `strings`, so a name read from data finds its id.
    string_slots: []const u32,
    /// Each unit's string ids, from `unit_string_starts[unit]`, to the story's.
    string_map: []const StringId,
    unit_string_starts: []const u32,
    folders: []const Folder,
    /// Each listing file's folder.
    file_folders: []const u32,
    declarations: []const Declaration,
    unit_declaration_starts: []const u32,
    data_files: []const DataFile,
    slots: []const Slot,
    /// Whether a rule of the tree broke: such a story doesn't link.
    failed: bool,

    pub fn story_string(tree: *const Tree, unit: u32, id: StringId) StringId {
        const start = tree.unit_string_starts[unit];
        assert(start + id.to_int() < tree.unit_string_starts[unit + 1]);
        return tree.string_map[start + id.to_int()];
    }

    pub fn story_declaration(tree: *const Tree, unit: u32, local: u32) u32 {
        const start = tree.unit_declaration_starts[unit];
        assert(start + local < tree.unit_declaration_starts[unit + 1]);
        return start + local;
    }

    pub fn folder_namespace(tree: *const Tree, folder: u32) Namespace {
        assert(folder < tree.folders.len);
        return @fromBackingInt(@intCast(folder));
    }

    /// The level `folder` is in (§8.9): the subfolder of the root that holds it, or the
    /// root, 0.
    pub fn level_of(tree: *const Tree, folder: u32) u32 {
        assert(folder < tree.folders.len);
        var current = folder;
        for (0..limits.folder_depth_max + 1) |_| {
            if (current == 0) return 0;
            const parent = tree.folders[current].parent;
            if (parent == 0) return current;
            current = parent;
        }
        unreachable;
    }

    pub fn declaration_namespace(tree: *const Tree, declaration: u32) Namespace {
        assert(declaration < tree.declarations.len);
        return @fromBackingInt(@intCast(@as(u32, @intCast(tree.folders.len)) + declaration));
    }

    /// The id of `text`, if a name of the story is spelled so.
    pub fn find_string(tree: *const Tree, text: []const u8) ?StringId {
        return unit_strings.find_in(tree.strings, tree.string_slots, text);
    }

    /// What `name` names in `namespace`, if anything.
    pub fn find(tree: *const Tree, namespace: Namespace, name: StringId) ?Target {
        return find_in(tree.slots, @backingInt(namespace), name);
    }
};

pub fn find_in(slots: []const Slot, namespace: u32, name: StringId) ?Target {
    assert(std.math.isPowerOfTwo(slots.len));
    assert(namespace != empty_namespace);
    const mask: u32 = @intCast(slots.len - 1);
    var slot = slot_hash(namespace, name) & mask;
    var probes: u32 = 0;
    while (slots[slot].namespace != empty_namespace) : (slot = (slot + 1) & mask) {
        assert(probes < slots.len);
        probes += 1;
        const entry = slots[slot];
        if (entry.namespace == namespace and entry.name == name) return entry.target;
    }
    return null;
}

pub fn slot_hash(namespace: u32, name: StringId) u32 {
    const key = [2]u32{ namespace, name.to_int() };
    return @truncate(std.hash.Wyhash.hash(0, std.mem.asBytes(&key)));
}

/// Each buffer's length, from the units' counts and the files' paths.
const Lengths = struct {
    units: u32,
    files: u32,
    strings: u32,
    string_bytes: u32,
    declarations: u32,
    /// A folder for each `/` of each file's path at most, and the root.
    folders: u32,
    data_files: u32,
    /// The longest Ziggy file: the data step's buffers hold it.
    ziggy_bytes_max: u32,

    fn of(imported: *const Imported) Lengths {
        var lengths: Lengths = .{
            .units = @intCast(imported.units.len),
            .files = @intCast(imported.listing.files.len),
            .strings = 1,
            .string_bytes = 0,
            .declarations = 0,
            .folders = 1,
            .data_files = 0,
            .ziggy_bytes_max = 0,
        };
        for (0..imported.units.len) |index| {
            const unit = imported.unit(@intCast(index));
            lengths.strings += unit.strings.count();
            lengths.string_bytes += @intCast(unit.strings.bytes.len);
            lengths.declarations += @intCast(unit.declarations.len);
        }
        // A folder's name is a piece of a file's path.
        for (imported.listing.files) |file| {
            lengths.string_bytes += @intCast(file.path.len);
            lengths.folders += @intCast(std.mem.count(u8, file.path, "/"));
            if (file.kind == .script) continue;
            // A data name is a piece of its file, and takes two bytes at least: `a,`.
            const bytes: u32 = @intCast(file.bytes.len);
            lengths.string_bytes += bytes;
            lengths.strings += bytes / 2 + 1;
            lengths.declarations += bytes / 2 + 1;
            lengths.data_files += @intFromBool(file.kind == .document);
            lengths.ziggy_bytes_max = @max(lengths.ziggy_bytes_max, bytes);
        }
        lengths.strings += lengths.folders;
        assert(lengths.strings >= lengths.folders);
        return lengths;
    }

    fn slots(lengths: Lengths) u32 {
        return unit_names.slots_for(lengths.declarations + lengths.folders + lengths.data_files);
    }
};

const Buffers = struct {
    strings: unit_strings.Buffers,
    string_map: []StringId,
    unit_string_starts: []u32,
    folders: []Folder,
    file_folders: []u32,
    declarations: []Declaration,
    unit_declaration_starts: []u32,
    data_files: []DataFile,
    slots: []Slot,
    data: story_data.Buffers,

    fn carve(carver: *Carver, lengths: Lengths) Buffers {
        const buffers: Buffers = .{
            .strings = .{
                .bytes = carver.take(u8, lengths.string_bytes),
                .ends = carver.take(u32, lengths.strings),
                .slots = carver.take(u32, unit_strings.slots_for(lengths.strings)),
            },
            .string_map = carver.take(StringId, lengths.strings),
            .unit_string_starts = carver.take(u32, lengths.units + 1),
            .folders = carver.take(Folder, lengths.folders),
            .file_folders = carver.take(u32, lengths.files),
            .declarations = carver.take(Declaration, lengths.declarations),
            .unit_declaration_starts = carver.take(u32, lengths.units + 1),
            .data_files = carver.take(DataFile, lengths.data_files),
            .slots = carver.take(Slot, lengths.slots()),
            .data = .carve(carver, lengths.ziggy_bytes_max),
        };
        assert(carver.counting or buffers.folders.len == lengths.folders);
        assert(carver.counting or buffers.slots.len == lengths.slots());
        return buffers;
    }
};

/// The bytes of memory `build` needs for `imported`.
pub fn memory_bytes(imported: *const Imported) u64 {
    var carver: Carver = .counting_only;
    _ = Buffers.carve(&carver, .of(imported));
    assert(carver.used > 0);
    return carver.used;
}

/// A tree being filled.
pub const State = struct {
    imported: *const Imported,
    buffers: Buffers,
    strings: unit_strings.Builder,
    folders_count: u32 = 0,
    declarations_count: u32 = 0,
    data_files_count: u32 = 0,
    sink: *Sink,
    total_before: u32,

    pub fn intern(state: *State, text: []const u8) StringId {
        // The buffers hold every unit's strings and a name for each two bytes of data.
        return state.strings.intern(text) catch unreachable;
    }

    /// Adds `declaration` and finds it in its namespace: the declaration of that name the
    /// namespace had, if any. Then it is reported, and the new one stays out of the table.
    pub fn add_declaration(state: *State, declaration: Declaration) ?Target {
        const index = state.declarations_count;
        assert(declaration.scope == none or declaration.scope < index);
        state.buffers.declarations[index] = declaration;
        state.declarations_count += 1;
        const namespace = namespace_of(state, declaration) orelse return null;
        const target: Target = .{ .kind = .declaration, .index = index };
        const found = state.insert(namespace, declaration.name, target) orelse return null;
        add_duplicate(state, index, found);
        return found;
    }

    pub fn insert(state: *State, namespace: u32, name: StringId, target: Target) ?Target {
        const slots = state.buffers.slots;
        assert(std.math.isPowerOfTwo(slots.len));
        const mask: u32 = @intCast(slots.len - 1);
        var slot = slot_hash(namespace, name) & mask;
        // At most half the slots are full, so an empty one comes.
        var probes: u32 = 0;
        while (slots[slot].namespace != empty_namespace) : (slot = (slot + 1) & mask) {
            assert(probes < slots.len);
            probes += 1;
            const entry = slots[slot];
            if (entry.namespace == namespace and entry.name == name) return entry.target;
        }
        slots[slot] = .{ .namespace = namespace, .name = name, .target = target };
        return null;
    }
};

/// The slots of a tree of `imported`'s two tables: its strings' and its names'. `compact`
/// fills at most as many.
pub const SlotsLengths = struct { strings: u32, names: u32 };

pub fn slots_lengths(imported: *const Imported) SlotsLengths {
    const lengths: Lengths = .of(imported);
    const result: SlotsLengths = .{
        .strings = unit_strings.slots_for(lengths.strings),
        .names = lengths.slots(),
    };
    assert(std.math.isPowerOfTwo(result.strings) and std.math.isPowerOfTwo(result.names));
    return result;
}

/// `tree` with both tables refilled into the fewest slots that keep each at most half full,
/// in `string_slots` and `slots`, `slots_lengths` long: the strings in id order, the names in
/// the order of `tree`'s slots, so the same tree always gives the same tables. The tree
/// sized its own for the most names its files could give.
pub fn compact(tree: *const Tree, string_slots: []u32, slots: []Slot) Tree {
    var result = tree.*;
    const strings_count = tree.strings.count();
    const string_table = string_slots[0..unit_strings.slots_for(strings_count)];
    const buffers: unit_strings.Buffers = .{
        // Read only: the strings are refilled into the slots alone.
        .bytes = @constCast(tree.strings.bytes),
        .ends = @constCast(tree.strings.ends),
        .slots = string_table,
    };
    // A tree's strings are each there once.
    _ = unit_strings.Builder.init_loaded(buffers, strings_count) catch unreachable;
    result.string_slots = string_table;
    var names: u32 = 0;
    for (tree.slots) |slot| names += @intFromBool(slot.namespace != empty_namespace);
    const table = slots[0..unit_names.slots_for(names)];
    assert(table.len <= tree.slots.len);
    for (table) |*slot| slot.* = .{
        .namespace = empty_namespace,
        .name = .none,
        .target = .{ .kind = .declaration, .index = none },
    };
    const mask: u32 = @intCast(table.len - 1);
    for (tree.slots) |slot| {
        if (slot.namespace == empty_namespace) continue;
        var at = slot_hash(slot.namespace, slot.name) & mask;
        var probes: u32 = 0;
        while (table[at].namespace != empty_namespace) : (at = (at + 1) & mask) {
            // At most half the slots are full, so an empty one comes.
            assert(probes < table.len);
            probes += 1;
        }
        table[at] = slot;
    }
    result.slots = table;
    return result;
}

/// The most declarations a tree of `imported` holds: its buffer's length.
pub fn declarations_max(imported: *const Imported) u32 {
    const lengths: Lengths = .of(imported);
    assert(lengths.folders >= 1);
    return lengths.declarations;
}

/// The tree of `imported`, which didn't fail, in `memory`, `memory_bytes(imported)` long.
pub fn build(
    imported: *const Imported,
    memory: []align(memory_carver.alignment_max) u8,
    sink: *Sink,
) Tree {
    assert(!imported.failed());
    assert(memory.len >= memory_bytes(imported));
    const lengths: Lengths = .of(imported);
    var carver: Carver = .init(memory);
    var state: State = .{
        .imported = imported,
        .buffers = .carve(&carver, lengths),
        .strings = undefined,
        .sink = sink,
        .total_before = sink.total(),
    };
    state.strings = .init(state.buffers.strings);
    // Empty slots are whole, so an image of the tree is the same bytes every time.
    for (state.buffers.slots) |*slot| slot.* = .{
        .namespace = empty_namespace,
        .name = .none,
        .target = .{ .kind = .declaration, .index = none },
    };
    merge_strings(&state);
    add_folders(&state);
    for (0..imported.units.len) |unit| add_unit_declarations(&state, @intCast(unit));
    state.buffers.unit_declaration_starts[imported.units.len] = state.declarations_count;
    story_data.add(&state);
    check_limits(&state);
    const buffers = state.buffers;
    return .{
        .strings = state.strings.strings(),
        .string_slots = state.buffers.strings.slots,
        .string_map = buffers.string_map[0..buffers.unit_string_starts[imported.units.len]],
        .unit_string_starts = buffers.unit_string_starts,
        .folders = buffers.folders[0..state.folders_count],
        .file_folders = buffers.file_folders,
        .declarations = buffers.declarations[0..state.declarations_count],
        .unit_declaration_starts = buffers.unit_declaration_starts,
        .data_files = buffers.data_files[0..state.data_files_count],
        .slots = buffers.slots,
        .failed = sink.total() > state.total_before,
    };
}

/// Each unit's strings, interned into the story's, in unit order.
fn merge_strings(state: *State) void {
    const imported = state.imported;
    var mapped: u32 = 0;
    for (0..imported.units.len) |index| {
        const unit = imported.unit(@intCast(index));
        state.buffers.unit_string_starts[index] = mapped;
        for (0..unit.strings.count()) |id| {
            const text = unit.strings.get(.from_int(@intCast(id)));
            // The buffers hold every unit's strings and bytes.
            state.buffers.string_map[mapped] = state.strings.intern(text) catch unreachable;
            mapped += 1;
        }
    }
    state.buffers.unit_string_starts[imported.units.len] = mapped;
    assert(mapped <= state.buffers.string_map.len);
}

/// The root, then each folder a file's path names, its parent's before it: sorted paths put
/// a folder's path before those inside it. Each is a name of its parent.
fn add_folders(state: *State) void {
    assert(state.folders_count == 0);
    state.buffers.folders[0] = .{
        .name = unit_strings.empty,
        .parent = none,
        .path = story_diagnostics.story_path,
    };
    state.folders_count = 1;
    for (state.imported.listing.files, 0..) |file, file_index| {
        var folder: u32 = 0;
        var start: usize = 0;
        while (std.mem.indexOfScalarPos(u8, file.path, start, '/')) |slash| : (start = slash + 1) {
            const name = state.strings.intern(file.path[start..slash]) catch unreachable;
            const target: Target = .{ .kind = .folder, .index = state.folders_count };
            if (state.insert(folder, name, target)) |found| {
                assert(found.kind == .folder);
                folder = found.index;
                continue;
            }
            state.buffers.folders[state.folders_count] = .{
                .name = name,
                .parent = folder,
                .path = file.path[0..slash],
            };
            folder = state.folders_count;
            state.folders_count += 1;
        }
        state.buffers.file_folders[file_index] = folder;
    }
    assert(state.folders_count <= state.buffers.folders.len);
}

/// The declarations of the unit at `unit`, each in its scope's namespace.
fn add_unit_declarations(state: *State, unit_index: u32) void {
    const imported = state.imported;
    const unit = imported.unit(unit_index);
    const file = imported.units[unit_index].file;
    const folder = state.buffers.file_folders[file];
    const start = state.declarations_count;
    state.buffers.unit_declaration_starts[unit_index] = start;
    const string_start = state.buffers.unit_string_starts[unit_index];
    for (unit.declarations) |local| {
        const position = unit.position(local.position);
        _ = state.add_declaration(.{
            .kind = local.kind_of(),
            .name = state.buffers.string_map[string_start + local.name.to_int()],
            .scope = if (local.scope.is_none()) none else start + local.scope.to_int(),
            .folder = folder,
            .file = file,
            .unit = unit_index,
            .place = .{ .line = position.line, .column = position.column },
        });
    }
}

fn namespace_of(state: *const State, declaration: Declaration) ?u32 {
    return switch (declaration.kind) {
        .actor, .answer => null,
        .@"enum", .item => @backingInt(Namespace.items),
        else => if (declaration.scope == none)
            declaration.folder
        else
            state.folders_count + declaration.scope,
    };
}

/// `'a' is already declared in this folder, at b.krt:1:5`, `'market' is already a folder
/// in this folder`, `'.lit' is already an item of enum 'Lamp', at fair.krt:1:13` or
/// `'.Lamp' is already an enum, at …`.
pub fn add_duplicate(state: *State, index: u32, found: Target) void {
    const declaration = state.buffers.declarations[index];
    const path = state.imported.listing.files[declaration.file].path;
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // Every message fits: two names and a path, each cut.
    write_duplicate(state, &writer, declaration, found) catch unreachable;
    state.sink.add(path, .duplicate_name, declaration.place, writer.buffered());
}

fn write_duplicate(
    state: *const State,
    writer: *std.Io.Writer,
    declaration: Declaration,
    found: Target,
) std.Io.Writer.Error!void {
    const strings = state.strings.strings();
    const name = strings.get(declaration.name);
    switch (found.kind) {
        .declaration => {},
        .folder => {
            try unit_names.write_quoted(writer, "", name);
            return writer.writeAll(" is already a folder in this folder");
        },
        .data_file => {
            try unit_names.write_quoted(writer, "", name);
            try writer.writeAll(" is already a data file in this folder, ");
            const data_file = state.buffers.data_files[found.index];
            return write_path(writer, state.imported.listing.files[data_file.document].path);
        },
    }
    const first = state.buffers.declarations[found.index];
    if (declaration.kind == .@"enum" or declaration.kind == .item) {
        try unit_names.write_quoted(writer, ".", name);
        if (first.kind == .@"enum") {
            try writer.writeAll(" is already an enum");
        } else {
            try writer.writeAll(" is already an item of enum ");
            const owner = state.buffers.declarations[first.scope];
            try unit_names.write_quoted(writer, "", strings.get(owner.name));
        }
    } else {
        try unit_names.write_quoted(writer, "", name);
        try writer.writeAll(" is already declared in this folder");
    }
    const path = state.imported.listing.files[first.file].path;
    try writer.writeAll(", at ");
    try write_path(writer, path);
    try writer.print(":{d}:{d}", .{ first.place.line, first.place.column });
}

/// The longest path a message holds: a longer one is cut to its end, after `...`.
const quoted_path_bytes_max = 96;

pub fn write_path(writer: *std.Io.Writer, path: []const u8) std.Io.Writer.Error!void {
    assert(path.len > 0);
    if (path.len <= quoted_path_bytes_max) return writer.writeAll(path);
    var cut = path.len - (quoted_path_bytes_max - 3);
    // Forward to the start of a code point: never more than 3 continuation bytes.
    while (cut < path.len and path[cut] & 0xc0 == 0x80) cut += 1;
    try writer.print("...{s}", .{path[cut..]});
}

/// The story-wide limits of spec §13.1 that the declarations, the data files and the units'
/// tables show.
fn check_limits(state: *State) void {
    assert(state.declarations_count <= state.buffers.declarations.len);
    var counts: std.EnumArray(DeclarationKind, u32) = .initFill(0);
    for (state.buffers.declarations[0..state.declarations_count]) |declaration| {
        counts.set(declaration.kind, counts.get(declaration.kind) + 1);
    }
    var sites: u32 = 0;
    var extern_functions: u32 = 0;
    for (0..state.imported.units.len) |index| {
        const tables = state.imported.unit(@intCast(index)).tables;
        sites += @intCast(tables.variation_sites.len);
        for (tables.functions) |function| {
            extern_functions += @intFromBool(function.flags.@"extern");
        }
    }
    const declares = "declares";
    const holds = "holds";
    const checks = [_]struct { u32, u32, []const u8, []const u8 }{
        .{ counts.get(.@"enum"), limits.enums_max, declares, "enums" },
        .{ counts.get(.variable), limits.variables_max, declares, "variables" },
        .{ counts.get(.area), limits.areas_per_story_max, declares, "areas" },
        .{ counts.get(.character), limits.characters_max, declares, "characters" },
        .{
            counts.get(.character) + counts.get(.prop),
            limits.actors_max,
            declares,
            "characters and props",
        },
        .{ state.data_files_count, limits.data_files_per_story_max, holds, "data files" },
        .{ sites, limits.variation_sites_max, holds, "variation sites" },
        .{ extern_functions, limits.extern_functions_max, declares, "extern functions" },
    };
    for (checks) |check| {
        const count, const limit, const verb, const noun = check;
        if (count <= limit) continue;
        var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
        const message = std.fmt.bufPrint(&buffer, "a story {s} at most {d} {s}", .{
            verb,
            limit,
            noun,
        }) catch unreachable;
        state.sink.add(story_diagnostics.story_path, .limit, null, message);
    }
    check_data_items(state);
}

/// Each enum of the data holds at most `items_per_enum_max` items: a script's enum is its
/// unit's to check. An enum's items follow it in the declarations.
fn check_data_items(state: *State) void {
    const declarations = state.buffers.declarations[0..state.declarations_count];
    var run_scope: u32 = none;
    var run: u32 = 0;
    for (declarations) |declaration| {
        if (declaration.kind != .item or declaration.origin == .script) {
            run_scope = none;
            continue;
        }
        if (declaration.scope != run_scope) {
            run_scope = declaration.scope;
            run = 0;
        }
        run += 1;
        if (run != limits.items_per_enum_max + 1) continue;
        const found = declarations[run_scope];
        assert(found.kind == .@"enum");
        var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        // A name, cut, and a few words fit.
        writer.writeAll("enum ") catch unreachable;
        unit_names.write_quoted(&writer, "", state.strings.strings().get(found.name)) catch
            unreachable;
        writer.print(" has more than {d} items", .{limits.items_per_enum_max}) catch unreachable;
        const path = state.imported.listing.files[found.file].path;
        state.sink.add(path, .limit, found.place, writer.buffered());
    }
}
