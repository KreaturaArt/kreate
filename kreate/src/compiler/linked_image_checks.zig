//! `linked_image.load`'s checks of the story's own sections: first the records as the image
//! holds them, before any becomes the story's (`check_records`), then the story they made
//! (`check_story`). A story that passes has every index in range and of the kind its slot
//! takes, every range inside its section, and writes the image it was loaded from again.
//! What the link proved of its meaning (types, the reach rule, the paths' ends) is trusted:
//! only the link makes a linked story.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const kreate_data = @import("kreate_data");
const unit_module = @import("unit.zig");
const unit_tables = @import("unit_tables.zig");
const unit_strings = @import("unit_strings.zig");
const unit_instructions = @import("unit_instructions.zig");
const unit_image = @import("unit_image.zig");
const unit_image_tables = @import("unit_image_tables.zig");
const story_tree = @import("story_tree.zig");
const story_files = @import("story_files.zig");
const story_resolve = @import("story_resolve.zig");
const story_documents = @import("story_documents.zig");
const story_linked = @import("story_linked.zig");
const story_state_keys = @import("story_state_keys.zig");
const story_paths = @import("story_paths.zig");
const Id = @import("line_lock.zig").Id;
const no_id = @import("story_line_ids.zig").no_id;
const linked_image = @import("linked_image.zig");

const Fault = linked_image.Fault;
const Linked = story_linked.Linked;
const LinkedUnit = story_linked.LinkedUnit;
const Position = unit_module.Position;
const StringId = unit_module.StringId;
const DeclarationKind = unit_module.DeclarationKind;
const ReferenceForm = unit_module.ReferenceForm;
const Range = unit_tables.Range;
const Target = core.code.Target;
const Opcode = unit_instructions.Opcode;
const KeyedMap = story_documents.KeyedMap;
const ImageFile = linked_image.ImageFile;
const ImageFolder = linked_image.ImageFolder;
const ImageDeclaration = linked_image.ImageDeclaration;
const ImageDataFile = linked_image.ImageDataFile;
const ImageSlot = linked_image.ImageSlot;
const ImagePath = linked_image.ImagePath;
const none = story_tree.none;
const no_node = kreate_data.document.none;

/// The story's sections as the image holds them, copied.
pub const Records = struct {
    strings: unit_module.Strings,
    string_slots: []const u32,
    /// As long as `string_slots`: the slots are filled again here, and must come out the same.
    string_slots_rebuilt: []u32,
    path_bytes_count: u32,
    files: []const ImageFile,
    folders: []const ImageFolder,
    declarations: []const ImageDeclaration,
    data_files: []const ImageDataFile,
    slots: []const ImageSlot,
    units: []const LinkedUnit,
    positions: []const Position,
    references_count: u32,
    targets: []const u32,
    paths: []const ImagePath,
    path_steps: []const StringId,
    data_bytes_count: u32,
    variable_kinds: []const u8,
    function_kinds: []const u8,
    parameter_types: []const story_linked.ParameterType,
};

/// The counts of §13.1 the runtime's buffers rely on, and the counts that must match.
pub fn check_counts(counts: anytype) Fault!void {
    const checks = [_]struct { u32, u64 }{
        .{ counts.files, limits.files_per_story_max },
        .{ counts.folders, limits.files_per_story_max + 1 },
        .{ counts.units, counts.files },
        .{ counts.data_files, limits.data_files_per_story_max },
        .{ counts.keyed_maps, limits.enums_max },
        .{ counts.targets, counts.references },
        .{ counts.paths, counts.references },
        .{ counts.path_steps, counts.reference_names },
        .{
            counts.data_bytes,
            @as(u64, limits.data_file_bytes_max) *
                (2 * @as(u64, counts.data_files) + counts.tag_schema),
        },
        .{ counts.variables, limits.variables_max },
        .{ counts.variable_kinds, counts.variables },
        .{ counts.areas, limits.areas_per_story_max },
        .{ counts.enums, limits.enums_max },
        .{ counts.characters, limits.characters_max },
        .{ counts.actors, limits.actors_max },
        .{ counts.start_area, 1 },
        .{ counts.tag_schema, 1 },
        .{ counts.languages, limits.languages_max },
    };
    for (checks) |check| {
        if (check[0] > check[1]) return error.InvalidCount;
    }
    if (counts.targets != counts.references) return error.InvalidCount;
    if (counts.variable_kinds != counts.variables) return error.InvalidCount;
    if (counts.function_kinds != counts.functions) return error.InvalidCount;
    if (counts.parameter_types != counts.declarations) return error.InvalidCount;
    if (counts.string_ends == 0 or counts.files == 0 or counts.folders == 0) {
        return error.InvalidCount;
    }
    // A story without a lock file has none.
    if (counts.line_ids != 0 and counts.line_ids != counts.messages) return error.InvalidCount;
}

/// Each parameter's type is one a parameter has, its enum an enum's declaration; no other
/// declaration has one. The declarations' kinds are checked before.
fn check_parameter_types(records: *const Records) Fault!void {
    const declarations = records.declarations;
    assert(records.parameter_types.len == declarations.len);
    for (declarations, records.parameter_types) |declaration, the_type| {
        if (!the_type.fits()) return error.InvalidParameterType;
        const kind = the_type.kind_of();
        if (kind == .unknown) continue;
        if (declaration.kind != @backingInt(unit_module.DeclarationKind.parameter)) {
            return error.InvalidParameterType;
        }
        if (kind != .set) continue;
        const index = the_type.enum_declaration;
        if (index >= declarations.len) return error.InvalidParameterType;
        if (declarations[index].kind != @backingInt(unit_module.DeclarationKind.@"enum")) {
            return error.InvalidParameterType;
        }
    }
}

/// The start area, if any, is an area's record (spec §8.2.1).
pub fn check_start_area(linked: *const Linked) Fault!void {
    assert(linked.start_area.len <= 1);
    for (linked.start_area) |record| {
        if (record >= linked.tables.areas.len) return error.InvalidTarget;
    }
}

/// Each language is one kreate has the data of, and is there once.
pub fn check_languages(linked: *const Linked) Fault!void {
    assert(linked.languages.len <= limits.languages_max);
    for (linked.languages, 0..) |*code, index| {
        if (!code.is_valid()) return error.InvalidLanguage;
        for (linked.languages[0..index]) |*earlier| {
            if (std.mem.eql(u8, &earlier.bytes, &code.bytes)) return error.InvalidLanguage;
        }
    }
}

/// Each message has a line ID that no other has, or none. `sorted` is as long as the IDs.
pub fn check_line_ids(linked: *const Linked, sorted: []u32) Fault!void {
    assert(sorted.len == linked.line_ids.len);
    @memcpy(sorted, linked.line_ids);
    std.mem.sort(u32, sorted, {}, std.sort.asc(u32));
    for (sorted, 0..) |number, index| {
        if (number == no_id) return;
        if (number >= Id.count) return error.InvalidLineId;
        if (index > 0 and sorted[index - 1] == number) return error.InvalidLineId;
    }
}

/// The records, before they are read as the story's: every word a `load` converts is one
/// of its kind, and every slice a load takes is inside its section.
pub fn check_records(records: *const Records) Fault!void {
    assert(records.string_slots_rebuilt.len == records.string_slots.len);
    assert(records.data_files.len <= limits.data_files_per_story_max);
    try check_strings(records);
    try check_places(records);
    try check_units(records);
    try check_declarations(records);
    try check_data_files(records);
    try check_slots(records);
    for (records.positions) |position| {
        if (!position.fits(limits.file_bytes_max)) return error.InvalidPosition;
    }
    for (records.targets) |word| {
        if (target_of(word) == null) return error.InvalidTarget;
    }
    try check_path_records(records);
    try check_parameter_types(records);
    for ([2][]const u8{ records.variable_kinds, records.function_kinds }) |kinds| {
        for (kinds) |kind| {
            if (std.enums.fromInt(story_linked.VariableKind, kind) == null) {
                return error.InvalidVariableKind;
            }
        }
    }
}

/// String 0 is empty, the ends never decrease and end at the bytes', the bytes are UTF-8,
/// no string is there twice, and the slots are the ones the strings fill, in their order.
fn check_strings(records: *const Records) Fault!void {
    const strings = records.strings;
    unit_image.check_string_ends(strings) catch return error.InvalidStrings;
    const count: u32 = @intCast(strings.ends.len);
    const slots = records.string_slots;
    if (!std.math.isPowerOfTwo(slots.len) or slots.len < 2 * @as(u64, count)) {
        return error.InvalidStrings;
    }
    assert(records.string_slots_rebuilt.len == slots.len);
    const buffers: unit_strings.Buffers = .{
        // Read only: the rebuild fills the slots alone.
        .bytes = @constCast(strings.bytes),
        .ends = @constCast(strings.ends),
        .slots = records.string_slots_rebuilt,
    };
    _ = unit_strings.Builder.init_loaded(buffers, count) catch return error.InvalidStrings;
    if (!std.mem.eql(u32, slots, records.string_slots_rebuilt)) return error.InvalidStrings;
}

fn is_string(records: *const Records, id: StringId) bool {
    assert(records.strings.ends.len <= std.math.maxInt(u32));
    return !id.is_none() and id.to_int() < records.strings.ends.len;
}

/// The files' paths, then the folders', are `path_bytes` in order; each file has a known
/// kind and a folder; the root folder is first, and each other one's parent is before it.
fn check_places(records: *const Records) Fault!void {
    const folders = records.folders;
    var at: u32 = 0;
    for (records.files) |file| {
        if (file.path.start != at or file.path.count == 0) return error.InvalidFile;
        if (!file.path.fits(records.path_bytes_count)) return error.InvalidFile;
        at += file.path.count;
        assert(at <= records.path_bytes_count);
        if (std.enums.fromInt(story_files.Kind, file.kind) == null) return error.InvalidFile;
        if (file.folder >= folders.len) return error.InvalidFile;
    }
    for (folders, 0..) |folder, index| {
        if (folder.path.start != at or folder.path.count == 0) return error.InvalidFolder;
        if (!folder.path.fits(records.path_bytes_count)) return error.InvalidFolder;
        at += folder.path.count;
        assert(at <= records.path_bytes_count);
        if (!is_string(records, folder.name)) return error.InvalidFolder;
        const root = index == 0;
        if (root != (folder.parent == none)) return error.InvalidFolder;
        if (!root and folder.parent >= index) return error.InvalidFolder;
    }
    if (at != records.path_bytes_count) return error.InvalidFolder;
}

/// Each declaration has a known kind and origin, a name, a scope before it that it may stand
/// in, a folder and a file, and the unit of its file, or none for data's.
fn check_declarations(records: *const Records) Fault!void {
    const declarations = records.declarations;
    assert(declarations.len <= std.math.maxInt(u32));
    for (declarations, 0..) |declaration, index| {
        const kind = std.enums.fromInt(DeclarationKind, declaration.kind) orelse {
            return error.InvalidDeclaration;
        };
        const origin = std.enums.fromInt(story_tree.Origin, declaration.origin) orelse {
            return error.InvalidDeclaration;
        };
        if (!is_string(records, declaration.name)) return error.InvalidDeclaration;
        var scope_kind: ?DeclarationKind = null;
        if (declaration.scope != none) {
            if (declaration.scope >= index) return error.InvalidDeclaration;
            // Checked already: every declaration before this one has a known kind.
            scope_kind = @fromBackingInt(declarations[declaration.scope].kind);
        }
        if (!kind.may_stand_in(scope_kind)) return error.InvalidDeclaration;
        if (declaration.folder >= records.folders.len) return error.InvalidDeclaration;
        if (declaration.file >= records.files.len) return error.InvalidDeclaration;
        if ((origin == .script) != (declaration.unit != none)) return error.InvalidDeclaration;
        if (declaration.unit != none) {
            if (declaration.unit >= records.units.len) return error.InvalidDeclaration;
            const unit = records.units[declaration.unit];
            if (unit.file != declaration.file) return error.InvalidDeclaration;
        }
    }
}

/// Each data file has a name, a folder, a document and a schema of those kinds, and a read
/// flag; one that read has its bytes in `data_bytes`, one that didn't has none.
fn check_data_files(records: *const Records) Fault!void {
    for (records.data_files) |data_file| {
        if (!is_string(records, data_file.name)) return error.InvalidData;
        if (data_file.folder >= records.folders.len) return error.InvalidData;
        if (!is_file(records, data_file.document, .document)) return error.InvalidData;
        if (!is_file(records, data_file.schema, .schema)) return error.InvalidData;
        if (data_file.read > 1) return error.InvalidData;
        const ranges = [2]Range{ data_file.schema_bytes, data_file.document_bytes };
        for (ranges) |range| {
            if (!is_data_range(records, range)) return error.InvalidData;
            if (data_file.read == 0 and range.count != 0) return error.InvalidData;
            if (range.count > limits.data_file_bytes_max) return error.InvalidData;
        }
    }
}

fn is_file(records: *const Records, file: u32, kind: story_files.Kind) bool {
    assert(records.files.len <= limits.files_per_story_max);
    if (file >= records.files.len) return false;
    // Checked already: every file has a known kind.
    return records.files[file].kind == @backingInt(kind);
}

/// Inside `data_bytes`, and `{0, 0}` when empty, as the writer writes an empty one.
fn is_data_range(records: *const Records, range: Range) bool {
    if (range.count == 0) return range.start == 0;
    return range.fits(records.data_bytes_count);
}

/// The name table: a power of two of slots, at most half full. A full slot has a namespace,
/// a name and a target the story has, and a lookup from its hash finds it before any empty
/// slot or another of its name. An empty one is whole, as the tree writes it.
fn check_slots(records: *const Records) Fault!void {
    const slots = records.slots;
    if (!std.math.isPowerOfTwo(slots.len)) return error.InvalidSlot;
    var full: u32 = 0;
    for (slots) |slot| {
        if (slot.namespace == story_tree.empty_namespace) {
            if (!slot.name.is_none() or slot.kind != 0 or slot.index != none) {
                return error.InvalidSlot;
            }
            continue;
        }
        full += 1;
        if (!slot_fits(records, slot)) return error.InvalidSlot;
    }
    if (2 * @as(u64, full) > slots.len) return error.InvalidSlot;
    const mask: u32 = @intCast(slots.len - 1);
    for (slots, 0..) |slot, index| {
        if (slot.namespace == story_tree.empty_namespace) continue;
        var at = story_tree.slot_hash(slot.namespace, slot.name) & mask;
        var probes: u32 = 0;
        while (at != index) : (at = (at + 1) & mask) {
            // At most half the slots are full: an empty one ends the run before a lap.
            assert(probes < slots.len);
            probes += 1;
            const before = slots[at];
            if (before.namespace == story_tree.empty_namespace) return error.InvalidSlot;
            if (before.namespace == slot.namespace and before.name == slot.name) {
                return error.InvalidSlot;
            }
        }
    }
}

fn slot_fits(records: *const Records, slot: ImageSlot) bool {
    assert(slot.namespace != story_tree.empty_namespace);
    const folders: u32 = @intCast(records.folders.len);
    const declarations: u32 = @intCast(records.declarations.len);
    const namespace_fits = slot.namespace == @backingInt(story_tree.Namespace.items) or
        slot.namespace < @as(u64, folders) + declarations;
    if (!namespace_fits or !is_string(records, slot.name)) return false;
    return switch (slot.kind) {
        0 => slot.index < declarations,
        1 => slot.index < folders,
        2 => slot.index < records.data_files.len,
        else => false,
    };
}

/// Each unit is a script's, and their positions and references follow one another, all of
/// them.
fn check_units(records: *const Records) Fault!void {
    var positions: u32 = 0;
    var references: u32 = 0;
    for (records.units) |unit| {
        if (!is_file(records, unit.file, .script)) return error.InvalidUnit;
        if (unit.positions.start != positions) return error.InvalidUnit;
        if (!unit.positions.fits(records.positions.len)) return error.InvalidUnit;
        if (unit.references.start != references) return error.InvalidUnit;
        if (!unit.references.fits(records.references_count)) return error.InvalidUnit;
        positions += unit.positions.count;
        references += unit.references.count;
        assert(positions <= records.positions.len and references <= records.references_count);
    }
    if (positions != records.positions.len) return error.InvalidUnit;
    if (references != records.references_count) return error.InvalidUnit;
}

/// A target's word, if its kind is one.
fn target_of(word: u32) ?Target {
    const kind_bits: u4 = @intCast(word >> 28);
    if (std.enums.fromInt(Target.Kind, kind_bits) == null) return null;
    const target: Target = @bitCast(word);
    assert(target.kind == @as(Target.Kind, @fromBackingInt(kind_bits)));
    return target;
}

/// Each path starts at a target of a known kind and steps by names inside `path_steps`;
/// its end's marker has a known kind and its name is inside `data_bytes`.
fn check_path_records(records: *const Records) Fault!void {
    assert(records.paths.len <= records.references_count);
    for (records.path_steps) |step| {
        if (!is_string(records, step)) return error.InvalidPath;
    }
    const steps: u32 = @intCast(records.path_steps.len);
    for (records.paths) |*path| {
        if (!path_fits(path, steps, records.data_bytes_count)) return error.InvalidPath;
    }
}

/// Whether `path` is one of a story with so many path steps and data bytes: its fields can be
/// read, but may still name what the story hasn't (`check_story`).
pub fn path_fits(path: *const ImagePath, path_steps: u32, data_bytes: u32) bool {
    const start = target_of(path.start) orelse return false;
    if (start.kind == .path) return false;
    if (!path.steps.fits(path_steps)) return false;
    if (std.enums.fromInt(kreate_data.schema.MarkerKind, path.marker_kind) == null) return false;
    if (!path.marker_range.is_valid()) return false;
    const name = path.marker_name;
    return if (name.count == 0) name.start == 0 else name.fits(data_bytes);
}

/// The story the records made: its references, their targets, the paths' starts and ends,
/// the keyed maps and the structure tables, checked as a unit's are, through `view`: the
/// story as one unit, its declarations in `declarations`.
pub fn check_story(linked: *const Linked, declarations: []unit_module.Declaration) Fault!void {
    assert(linked.targets.len == linked.references.len);
    const view = unit_of(linked, declarations);
    unit_image.check_references(&view) catch return error.InvalidReference;
    for (linked.paths) |path| {
        if (!names_record(linked, path.start)) return error.InvalidPath;
        try check_path_end(linked, path.end);
    }
    for (linked.references, linked.targets) |reference, target| {
        if (!names_record(linked, target)) return error.InvalidTarget;
        if (!names(linked, reference.form_of(), target)) return error.InvalidTarget;
    }
    try check_keyed_maps(linked);
    try unit_image_tables.check_with(&view, Operands{ .linked = linked });
}

/// The state's order is every state entry once (spec §8.11.1): each of a kind, of a record
/// in its table, none twice, as many as there are. Its sorting is the link's, trusted.
pub fn check_state_order(linked: *const Linked, seen: []u64) Fault!void {
    const tables = &linked.tables;
    const count = story_state_keys.entries_count(tables);
    if (linked.state_order.len != count) return error.InvalidStateOrder;
    assert(seen.len * 64 > count);
    @memset(seen, 0);
    const lengths = [_]u32{
        @intCast(tables.variables.len),
        @intCast(tables.areas.len),
        @intCast(tables.cues.len),
        @intCast(tables.options.len),
        @intCast(tables.variation_sites.len),
    };
    for (linked.state_order) |entry| {
        const kind = std.enums.fromInt(story_state_keys.Kind, entry.kind) orelse
            return error.InvalidStateOrder;
        const place = @backingInt(kind);
        if (entry.record >= lengths[place]) return error.InvalidStateOrder;
        var bit: u32 = entry.record;
        for (lengths[0..place]) |length| bit += length;
        const mask = @as(u64, 1) << @intCast(bit % 64);
        if (seen[bit / 64] & mask != 0) return error.InvalidStateOrder;
        seen[bit / 64] |= mask;
    }
}

/// The linked story as one unit, which the unit's checks read.
fn unit_of(linked: *const Linked, declarations: []unit_module.Declaration) unit_module.Unit {
    assert(declarations.len == linked.declarations.len);
    for (linked.declarations, declarations) |declaration, *local| {
        local.* = .{
            .kind = @backingInt(declaration.kind),
            .name = declaration.name,
            .scope = @fromBackingInt(declaration.scope),
            .position = .none,
        };
    }
    return .{
        .path = unit_strings.empty,
        .source_hash = 0,
        // A unit's positions are its source's: a story holds files of any size.
        .source_bytes = limits.file_bytes_max,
        .strings = linked.strings,
        .positions = linked.positions,
        .diagnostics = &.{},
        .diagnostics_dropped = 0,
        .declarations = declarations,
        .references = linked.references,
        .reference_names = linked.reference_names,
        .tables = linked.tables,
    };
}

/// A path's end: none, or a type of a data file that read, the shipped value there if known,
/// and a marker whose name is a slice of the file's schema.
fn check_path_end(linked: *const Linked, end: story_paths.PathEnd) Fault!void {
    assert(linked.documents.reads.len == linked.tree.data_files.len);
    const marker = end.marker;
    if (end.data_file == none) {
        const bare = end.type == none and end.node == no_node and marker.kind == .none and
            marker.limit == 0 and marker.name.len == 0 and marker.start == 0 and
            marker.range.is_any();
        if (!bare) return error.InvalidPath;
        return;
    }
    if (end.data_file >= linked.documents.reads.len) return error.InvalidPath;
    const read = linked.documents.reads[end.data_file] orelse return error.InvalidPath;
    if (end.type >= read.schema.types.len) return error.InvalidPath;
    if (end.node != no_node and !read.document.has_node(end.node)) return error.InvalidPath;
    const schema = read.schema.source;
    if (marker.start > schema.len) return error.InvalidPath;
    if (marker.name.len == 0) return;
    const name_start = @intFromPtr(marker.name.ptr);
    const schema_start = @intFromPtr(schema.ptr);
    if (name_start < schema_start) return error.InvalidPath;
    if (name_start - schema_start + marker.name.len > schema.len) return error.InvalidPath;
}

/// Whether `target` names what the story has, and a named option: only a name finds one.
fn names_record(linked: *const Linked, target: Target) bool {
    if (!linked.fits(target)) return false;
    if (target.kind != .option) return true;
    assert(target.index < linked.tables.options.len);
    return !linked.tables.options[target.index].declaration.is_none();
}

/// Whether a reference of `form` may name `target`, as the forms check lets it (spec §3.4.4,
/// story_forms.zig): a path starts at what its first names resolved to.
fn names(linked: *const Linked, form: ReferenceForm, target: Target) bool {
    if (target.kind != .path) return form_names(form, target.kind);
    assert(target.index < linked.paths.len);
    const start = linked.paths[target.index].start.kind;
    return switch (form) {
        .value => start == .data_file or form_names(.value, start),
        .item => start == .item,
        else => false,
    };
}

fn form_names(form: ReferenceForm, kind: Target.Kind) bool {
    return switch (form) {
        .value => switch (kind) {
            .variable, .parameter, .function, .cue, .option, .area => true,
            else => false,
        },
        .call => kind == .function,
        .use, .branch_use => kind == .routine,
        .target, .setting => kind == .variable,
        .history => kind == .cue or kind == .option or kind == .area,
        .folder => kind == .folder,
        .go, .answer_area => kind == .area,
        .with => kind == .cue,
        .speaker => kind == .character,
        .answer_key => kind == .character or kind == .actor,
        .event => kind == .event,
        .item => kind == .item or kind == .@"enum",
        .parameter_type => kind == .@"enum",
    };
}

/// The code's operands of reference kind: each a target a reference of a form its opcode
/// takes may name.
const Operands = struct {
    linked: *const Linked,

    pub fn reference_word_fits(operands: Operands, opcode: Opcode, word: u32) bool {
        const target = target_of(word) orelse return false;
        if (!names_record(operands.linked, target)) return false;
        for (std.enums.values(ReferenceForm)) |form| {
            if (!unit_instructions.takes_form(opcode, form)) continue;
            if (names(operands.linked, form, target)) return true;
        }
        return false;
    }
};

/// Each keyed map declares an enum once, from a data file that read, by a type of its schema.
fn check_keyed_maps(linked: *const Linked) Fault!void {
    const maps = linked.documents.keyed_maps;
    assert(maps.len <= limits.enums_max);
    const declarations = linked.declarations;
    for (maps, 0..) |map, index| {
        const enumeration = map.enum_declaration;
        if (enumeration >= declarations.len) return error.InvalidKeyedMap;
        if (declarations[enumeration].kind != .@"enum") return error.InvalidKeyedMap;
        for (maps[0..index]) |before| {
            if (before.enum_declaration == enumeration) return error.InvalidKeyedMap;
        }
        if (map.data_file >= linked.documents.reads.len) return error.InvalidKeyedMap;
        const read = linked.documents.reads[map.data_file] orelse return error.InvalidKeyedMap;
        if (map.entry_type >= read.schema.types.len) return error.InvalidKeyedMap;
    }
}

comptime {
    assert(@sizeOf(Target) == @sizeOf(u32));
    assert(std.enums.values(story_resolve.Event).len <= Target.index_max);
}
