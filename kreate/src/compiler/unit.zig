//! A unit: one `.krt` file compiled alone (M2), in the manner of Zig's AstGen. It is a pure
//! function of the file's path in the story and its bytes: names stay unresolved, and no
//! other file is read. The linker (M3) joins a story's units, and the Godot importer stores
//! one per file, as bytes (unit_image.zig).
//!
//! A unit holds only indices into its own sections, never pointers, so its sections are the
//! whole unit. It holds no source, tokens or tree: whatever must be reported later carries a
//! position (line, column and byte offset), so a unit's errors print without the source.
//!
//! The sections so far: the string table (unit_strings.zig), the positions, the diagnostics,
//! the declarations, the references and the structure tables (unit_tables.zig). Each later
//! step of M2 adds its own.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const unit_strings = @import("unit_strings.zig");
pub const unit_tables = @import("unit_tables.zig");
const memory_carver = @import("memory_carver.zig");
pub const Table = unit_tables.Table;

pub const StringId = unit_strings.StringId;
pub const empty_string = unit_strings.empty;
pub const Strings = unit_strings.Strings;
pub const PositionIndex = core.Index("position");
pub const DeclarationIndex = core.Index("declaration");
pub const ReferenceIndex = core.Index("reference");

/// The longest path a unit takes: a story's folders (at most `limits.folder_depth_max`) and
/// the file's name, joined by `/`.
pub const path_bytes_max: u32 = 1024;

/// At most this many diagnostics are kept per unit, in source order; past it they are only
/// counted (`Unit.diagnostics_dropped`), and printed as one line saying how many.
pub const diagnostics_max: u32 = limits.errors_per_file_max;
/// The longest diagnostic message, in bytes.
pub const message_bytes_max: u32 = 256;

/// Where something stands in the source: its byte offset, and its line and column counted
/// from 1, the column in code points (core.source_place).
pub const Position = extern struct {
    offset: u32,
    line: u32,
    column: u32,

    /// Whether the position can stand in a source of `source_bytes` bytes: a line or column
    /// is never more than one past its offset.
    pub fn fits(position: Position, source_bytes: u32) bool {
        assert(source_bytes <= limits.file_bytes_max);
        if (position.offset > source_bytes) return false;
        if (position.line == 0 or position.column == 0) return false;
        return position.line <= position.offset + 1 and position.column <= position.offset + 1;
    }
};

/// What kind of problem a diagnostic is; its message says the rest.
pub const DiagnosticCode = enum(u32) {
    /// What the grammar rejects, lexical errors included (spec §13.2.1, §13.2.2).
    syntax,
    /// A parser buffer filled: the file is denser than its size allows (parser.BufferLengths).
    too_dense,
    /// A name twice in one scope, or in the item namespace (spec §13.2.3.1, §3.5.3).
    duplicate_name,
    /// A name declared `true` or `false` (spec §13.2.3.5).
    reserved_name,
    /// Two items of one enum with one value (spec §13.2.6).
    duplicate_item_value,
    /// An enum with more than `limits.items_per_enum_max` items (spec §13.2.6).
    too_many_items,
    /// An `@name` that is no built-in (spec §13.2.3.7).
    unknown_builtin,
    /// A built-in where its class can't stand (spec §13.2.3.7, §6.2).
    builtin_form,
    /// A cue's, option's or area's bare name read inside itself (spec §6.5.5).
    self_name,
    /// `@picks_since(x)` where it is always 0 (spec §6.5.5).
    self_timing,
    /// Something where it can't stand (spec §13.2.4).
    placement,
    /// A limit of spec §13.1 that one file exceeds.
    limit,
    /// A range whose lower number doesn't stand first (spec §4.5.8).
    range,
};

/// A problem the unit found, in the file at `position`, or in the whole file when `position`
/// is `none`. The message is written when the unit is built, so printing it needs no source.
pub const Diagnostic = extern struct {
    /// A `DiagnosticCode`, kept as a word so a loaded image's bytes are checked before they
    /// are read as one (`code_of`).
    code: u32,
    position: PositionIndex,
    message: StringId,

    pub fn code_of(diagnostic: Diagnostic) DiagnosticCode {
        const code = std.enums.fromInt(DiagnosticCode, diagnostic.code);
        assert(code != null);
        return code.?;
    }
};

/// What a declaration declares (spec §4). Its scope (spec §3.2) is the file's folder or
/// another declaration, as `may_stand_in` says.
pub const DeclarationKind = enum(u32) {
    variable,
    @"enum",
    /// An enum's item, without its dot; its scope is its enum.
    item,
    function,
    routine,
    parameter,
    area,
    character,
    /// `actor NAME "handle"` at folder scope.
    prop,
    /// A character's `actor "handle"`: its name is the handle, and it names nothing.
    actor,
    cue,
    /// A named option, of a cue or an `ask`: its scope is its area or character.
    option,
    /// An `on` line: its name is the event, and it names nothing.
    answer,

    /// Whether a declaration of this kind stands in the file's folder (`scope` null) or in a
    /// declaration of kind `scope`.
    pub fn may_stand_in(kind: DeclarationKind, scope: ?DeclarationKind) bool {
        const outer = scope orelse return switch (kind) {
            .variable, .@"enum", .function, .routine, .area, .character, .prop => true,
            .answer => true,
            .item, .parameter, .actor, .cue, .option => false,
        };
        return switch (kind) {
            .variable, .cue, .option => outer == .area or outer == .character,
            .@"enum", .function, .routine, .area, .character, .prop => false,
            .item => outer == .@"enum",
            .parameter => outer == .function or outer == .routine,
            .actor, .answer => outer == .character,
        };
    }
};

/// The type a parameter names with a word (spec §4.5.8): `amount: int`. One that names an
/// enum has a `parameter_type` reference instead, and one without a type is `none`.
pub const ParameterWord = enum(u32) {
    none,
    int,
    float,
    bool,
    text,

    /// The type `text` names after a parameter's `:`. The words are names anywhere else.
    pub fn of(text: []const u8) ?ParameterWord {
        assert(text.len > 0);
        const word = std.meta.stringToEnum(ParameterWord, text) orelse return null;
        return if (word == .none) null else word;
    }
};

/// A name the file declares, unresolved: the linker joins the declarations of a folder's
/// files into its scope.
pub const Declaration = extern struct {
    /// A `DeclarationKind`, kept as a word so a loaded image's bytes are checked before they
    /// are read as one (`kind_of`).
    kind: u32,
    name: StringId,
    /// The declaration it stands in, before it in the section, or `none` for the folder.
    scope: DeclarationIndex,
    /// Where its name stands.
    position: PositionIndex,
    /// A parameter's `ParameterWord`, kept as a word as `kind` is; else 0.
    parameter_word: u32 = 0,
    /// The whole numbers an `int` parameter takes; else any.
    range: core.WholeRange = .any,

    pub fn word_of(declaration: Declaration) ParameterWord {
        const word = std.enums.fromInt(ParameterWord, declaration.parameter_word);
        assert(word != null);
        assert(word.? == .none or declaration.kind_of() == .parameter);
        return word.?;
    }

    pub fn kind_of(declaration: Declaration) DeclarationKind {
        const kind = std.enums.fromInt(DeclarationKind, declaration.kind);
        assert(kind != null);
        return kind.?;
    }
};

/// How a reference names what it names (spec §3.3): the linker checks the form against the
/// declaration it finds (§3.4.4).
pub const ReferenceForm = enum(u32) {
    /// `name` or `a.b` read as a value. Its detail is 1 when the first name is written
    /// `@"…"`, so `@"true"` is a name and `true` the truth value, else 0.
    value,
    /// `f(…)` in an expression; its detail is the number of arguments.
    call,
    /// `f(…)` as a row; its detail is the number of arguments.
    use,
    /// `f(…)` as a row of a branch of a row group, where no waiting use stands (spec
    /// §4.5.7.2); its detail is the number of arguments.
    branch_use,
    /// The variable an effect sets: `coins` in `coins + 1`.
    target,
    /// The argument of `@times`, `@this_visit` or `@picks_since`: a cue, option or area.
    history,
    /// An argument of `@reset`: a folder.
    folder,
    /// `go a`: an area.
    go,
    /// `who` in `go customer(who = .ned)`: its detail is its `go`'s reference, before it.
    setting,
    /// `with p`: a side cue.
    with,
    /// `mara:` before a text line.
    speaker,
    /// `talk` in `on talk: …`: an event (spec §8.7).
    event,
    /// An area of an `on` line.
    answer_area,
    /// The path in an `on` line's key: a prop or a character.
    answer_key,
    /// `.x`, `.Enum`, `.Enum.x`, then fields. Its detail is 0, or, for an argument of a call
    /// or a use, its place among them plus one: such items follow their call's reference.
    item,
    /// The enum a typed parameter takes: `CardKind` in `kind: .CardKind`. Its detail is the
    /// parameter's declaration.
    parameter_type,
};

/// A name the file uses, unresolved: a path of one or more names, looked up from `scope`
/// (spec §3.4) by the linker, which patches what points here like a relocation.
pub const Reference = extern struct {
    /// A `ReferenceForm`, kept as a word so a loaded image's bytes are checked before they
    /// are read as one (`form_of`).
    form: u32,
    /// Its path: `Unit.reference_names[names_start..][0..names_count]`. Each reference's
    /// names follow the one's before it.
    names_start: u32,
    names_count: u32,
    /// Where lookup starts: the function, routine, area or character it stands in, or
    /// `none` for the folder.
    scope: DeclarationIndex,
    /// What `ReferenceForm` says for its form; else 0.
    detail: u32,
    /// Where its first name stands.
    position: PositionIndex,

    pub fn form_of(reference: Reference) ReferenceForm {
        const form = std.enums.fromInt(ReferenceForm, reference.form);
        assert(form != null);
        return form.?;
    }
};

/// Whether a declaration of `kind` is a scope a reference is looked up from.
pub fn is_lookup_scope(kind: DeclarationKind) bool {
    return switch (kind) {
        .function, .routine, .area, .character => true,
        else => false,
    };
}

pub const Unit = struct {
    /// The file's path in the story, as `story.krt` or `market/square.krt`.
    path: StringId,
    /// `std.hash.Wyhash` with seed 0 over the file's bytes: what the unit was built from.
    source_hash: u64,
    source_bytes: u32,
    strings: Strings,
    positions: []const Position,
    /// In source order, those for the whole file first.
    diagnostics: []const Diagnostic,
    /// The diagnostics past `diagnostics_max`, counted but not kept.
    diagnostics_dropped: u32,
    /// In source order: each after the declaration it stands in.
    declarations: []const Declaration,
    /// In the order of the tree's nodes, which is close to source order, but that a call's
    /// item arguments follow its reference.
    references: []const Reference,
    /// The references' paths, one after the other.
    reference_names: []const StringId,
    tables: unit_tables.Tables,

    pub fn path_text(unit: *const Unit) []const u8 {
        assert(unit.path.to_int() < unit.strings.count());
        return unit.strings.get(unit.path);
    }

    pub fn position(unit: *const Unit, index: PositionIndex) Position {
        assert(index.to_int() < unit.positions.len);
        const result = unit.positions[index.to_int()];
        assert(result.fits(unit.source_bytes));
        return result;
    }
};

/// How long a unit's buffers are for a file of `source_bytes` bytes. Every string is a piece
/// of the source or the path, or a diagnostic's message. The rest is twice what the densest
/// inputs measured need (unit_buffers_test.zig), as parser.BufferLengths.
pub const UnitLengths = struct {
    string_bytes: u32,
    strings: u32,
    positions: u32,
    declarations: u32,
    references: u32,
    reference_names: u32,
    tables: unit_tables.Lengths,

    pub const base = 64;

    pub fn of(source_bytes: u32) UnitLengths {
        assert(source_bytes <= limits.file_bytes_max);
        var lengths: UnitLengths = .{
            .string_bytes = source_bytes + path_bytes_max + base,
            .strings = source_bytes + base,
            // The densest: `#a`, whose story tag and message have a position each, 1.5 bytes
            // apart, and a diagnostic's.
            .positions = 2 * source_bytes + diagnostics_max + base,
            // An item, `,.a`, three bytes. A reference takes a name and a byte after it, and
            // so does each name of a path.
            .declarations = 2 * source_bytes / 3 + base,
            .references = source_bytes + base,
            .reference_names = source_bytes + base,
            .tables = unit_tables.lengths_of(source_bytes),
        };
        lengths.string_bytes += diagnostics_max * message_bytes_max;
        lengths.strings += diagnostics_max;
        assert(lengths.strings >= 2 and lengths.positions >= 1);
        return lengths;
    }

    pub fn string_slots(lengths: UnitLengths) u32 {
        return unit_strings.slots_for(lengths.strings);
    }
};

/// The caller's storage for one unit, at least `UnitLengths.of(source_bytes)` long each.
pub const Buffers = struct {
    string_bytes: []u8,
    string_ends: []u32,
    string_slots: []u32,
    positions: []Position,
    diagnostics: []Diagnostic,
    declarations: []Declaration,
    references: []Reference,
    reference_names: []StringId,
    tables: unit_tables.Buffers,

    pub fn fit(buffers: *const Buffers, lengths: UnitLengths) bool {
        return buffers.string_bytes.len >= lengths.string_bytes and
            buffers.string_ends.len >= lengths.strings and
            buffers.string_slots.len >= lengths.string_slots() and
            buffers.positions.len >= lengths.positions and
            buffers.declarations.len >= lengths.declarations and
            buffers.references.len >= lengths.references and
            buffers.reference_names.len >= lengths.reference_names and
            buffers.diagnostics.len >= diagnostics_max and
            unit_tables.fit(&buffers.tables, lengths.tables);
    }

    /// Buffers of exactly `lengths`, cut from `carver`.
    pub fn carve(carver: *memory_carver.Carver, lengths: UnitLengths) Buffers {
        const buffers: Buffers = .{
            .string_bytes = carver.take(u8, lengths.string_bytes),
            .string_ends = carver.take(u32, lengths.strings),
            .string_slots = carver.take(u32, lengths.string_slots()),
            .positions = carver.take(Position, lengths.positions),
            .diagnostics = carver.take(Diagnostic, diagnostics_max),
            .declarations = carver.take(Declaration, lengths.declarations),
            .references = carver.take(Reference, lengths.references),
            .reference_names = carver.take(StringId, lengths.reference_names),
            .tables = unit_tables.carve(carver, lengths.tables),
        };
        assert(carver.counting or buffers.fit(lengths));
        return buffers;
    }
};

pub const Error = unit_strings.Builder.Error ||
    error{
        PathTooLong,
        PositionBufferFull,
        DeclarationBufferFull,
        ReferenceBufferFull,
        TableBufferFull,
    };

/// Fills a unit's sections; nothing is allocated.
pub const Builder = struct {
    buffers: Buffers,
    strings: unit_strings.Builder,
    path: StringId,
    source_hash: u64,
    source_bytes: u32,
    positions_count: u32 = 0,
    declarations_count: u32 = 0,
    references_count: u32 = 0,
    /// The reference names added; those past the last reference's are the next one's.
    reference_names_count: u32 = 0,
    diagnostics_count: u32 = 0,
    diagnostics_dropped: u32 = 0,
    table_counts: unit_tables.Lengths = .initFill(0),

    pub fn init(buffers: Buffers, path: []const u8, source: []const u8) Error!Builder {
        assert(source.len <= limits.file_bytes_max);
        assert(path.len > 0);
        if (path.len > path_bytes_max) return error.PathTooLong;
        var strings: unit_strings.Builder = .init(.{
            .bytes = buffers.string_bytes,
            .ends = buffers.string_ends,
            .slots = buffers.string_slots,
        });
        const path_id = try strings.intern(path);
        return .{
            .buffers = buffers,
            .strings = strings,
            .path = path_id,
            .source_hash = std.hash.Wyhash.hash(0, source),
            .source_bytes = @intCast(source.len),
        };
    }

    pub fn add_position(builder: *Builder, position: Position) Error!PositionIndex {
        assert(position.fits(builder.source_bytes));
        assert(builder.positions_count <= builder.buffers.positions.len);
        if (builder.positions_count == builder.buffers.positions.len) {
            return error.PositionBufferFull;
        }
        builder.buffers.positions[builder.positions_count] = position;
        builder.positions_count += 1;
        return .from_int(builder.positions_count - 1);
    }

    /// Adds a diagnostic where it belongs in source order, after those at the same offset;
    /// one for the whole file (`position` `none`) goes after the others of its kind. Past
    /// `diagnostics_max` it is only counted.
    pub fn add_diagnostic(
        builder: *Builder,
        code: DiagnosticCode,
        position: PositionIndex,
        message: []const u8,
    ) Error!void {
        assert(message.len > 0 and message.len <= message_bytes_max);
        assert(position.is_none() or position.to_int() < builder.positions_count);
        assert(builder.diagnostics_count <= diagnostics_max);
        if (builder.diagnostics_count == diagnostics_max) {
            builder.diagnostics_dropped += 1;
            return;
        }
        const diagnostic: Diagnostic = .{
            .code = @backingInt(code),
            .position = position,
            .message = try builder.strings.intern(message),
        };
        const diagnostics = builder.buffers.diagnostics;
        var at = builder.diagnostics_count;
        while (at > 0 and builder.comes_before(diagnostic, diagnostics[at - 1])) : (at -= 1) {
            diagnostics[at] = diagnostics[at - 1];
        }
        diagnostics[at] = diagnostic;
        builder.diagnostics_count += 1;
    }

    /// Adds a declaration after those before it in the source. Its scope is `none` (the
    /// folder) or a declaration added before it.
    pub fn add_declaration(
        builder: *Builder,
        kind: DeclarationKind,
        name: []const u8,
        scope: DeclarationIndex,
        position: PositionIndex,
    ) Error!DeclarationIndex {
        assert(scope.is_none() or scope.to_int() < builder.declarations_count);
        assert(position.to_int() < builder.positions_count);
        const declarations = builder.buffers.declarations;
        const scope_kind: ?DeclarationKind =
            if (scope.is_none()) null else declarations[scope.to_int()].kind_of();
        assert(kind.may_stand_in(scope_kind));
        if (builder.declarations_count == declarations.len) return error.DeclarationBufferFull;
        declarations[builder.declarations_count] = .{
            .kind = @backingInt(kind),
            .name = try builder.strings.intern(name),
            .scope = scope,
            .position = position,
        };
        builder.declarations_count += 1;
        return .from_int(builder.declarations_count - 1);
    }

    /// Gives the parameter just declared, `declaration`, the type its word names, and the
    /// `range` of an `int`.
    pub fn set_parameter_word(
        builder: *Builder,
        declaration: DeclarationIndex,
        word: ParameterWord,
        range: core.WholeRange,
    ) void {
        assert(declaration.to_int() + 1 == builder.declarations_count);
        assert(word != .none);
        assert(word == .int or range.is_any());
        const parameter = &builder.buffers.declarations[declaration.to_int()];
        assert(parameter.kind_of() == .parameter and parameter.word_of() == .none);
        parameter.parameter_word = @backingInt(word);
        parameter.range = range;
    }

    /// Adds the next name of the next reference's path (`add_reference`).
    pub fn add_reference_name(builder: *Builder, name: []const u8) Error!void {
        const names = builder.buffers.reference_names;
        assert(builder.reference_names_count <= names.len);
        if (builder.reference_names_count == names.len) return error.ReferenceBufferFull;
        names[builder.reference_names_count] = try builder.strings.intern(name);
        builder.reference_names_count += 1;
    }

    /// Adds a reference whose path is the names added since the last one.
    pub fn add_reference(
        builder: *Builder,
        form: ReferenceForm,
        scope: DeclarationIndex,
        detail: u32,
        position: PositionIndex,
    ) Error!ReferenceIndex {
        assert(position.to_int() < builder.positions_count);
        assert(scope.is_none() or
            is_lookup_scope(builder.buffers.declarations[scope.to_int()].kind_of()));
        const references = builder.buffers.references;
        const start = if (builder.references_count == 0) 0 else start: {
            const last = references[builder.references_count - 1];
            break :start last.names_start + last.names_count;
        };
        assert(builder.reference_names_count > start);
        if (builder.references_count == references.len) return error.ReferenceBufferFull;
        references[builder.references_count] = .{
            .form = @backingInt(form),
            .names_start = start,
            .names_count = builder.reference_names_count - start,
            .scope = scope,
            .detail = detail,
            .position = position,
        };
        builder.references_count += 1;
        return .from_int(builder.references_count - 1);
    }

    /// Adds `record` to `table`, after the records before it, and gives its index.
    pub fn add_record(
        builder: *Builder,
        comptime table: Table,
        record: table.Element(),
    ) Error!u32 {
        const buffer = @field(builder.buffers.tables, @tagName(table));
        const count = builder.table_counts.get(table);
        assert(count <= buffer.len);
        if (count == buffer.len) return error.TableBufferFull;
        buffer[count] = record;
        builder.table_counts.set(table, count + 1);
        assert(builder.table_counts.get(table) <= buffer.len);
        return count;
    }

    /// How many records `table` holds so far: the index the next one gets.
    pub fn records_count(builder: *const Builder, comptime table: Table) u32 {
        const count = builder.table_counts.get(table);
        assert(count <= @field(builder.buffers.tables, @tagName(table)).len);
        return count;
    }

    /// Counts `count` diagnostics past the cap, which were not added: kept, they would only
    /// be counted (`add_diagnostic`).
    pub fn add_dropped(builder: *Builder, count: u32) void {
        assert(count == 0 or builder.diagnostics_count == diagnostics_max);
        assert(builder.diagnostics_dropped <= std.math.maxInt(u32) - count);
        builder.diagnostics_dropped += count;
    }

    /// Whether `a` goes before `b`: the whole file's first, then by offset.
    fn comes_before(builder: *const Builder, a: Diagnostic, b: Diagnostic) bool {
        assert(builder.positions_count <= builder.buffers.positions.len);
        if (a.position.is_none()) return !b.position.is_none();
        if (b.position.is_none()) return false;
        const positions = builder.buffers.positions;
        return positions[a.position.to_int()].offset < positions[b.position.to_int()].offset;
    }

    /// The unit so far: reference names after the last reference are not part of it.
    pub fn unit(builder: *const Builder) Unit {
        assert(builder.positions_count <= builder.buffers.positions.len);
        const names_used = if (builder.references_count == 0) 0 else used: {
            const last = builder.buffers.references[builder.references_count - 1];
            break :used last.names_start + last.names_count;
        };
        const strings = builder.strings.strings();
        assert(builder.path.to_int() < strings.count());
        return .{
            .path = builder.path,
            .source_hash = builder.source_hash,
            .source_bytes = builder.source_bytes,
            .strings = strings,
            .positions = builder.buffers.positions[0..builder.positions_count],
            .diagnostics = builder.buffers.diagnostics[0..builder.diagnostics_count],
            .diagnostics_dropped = builder.diagnostics_dropped,
            .declarations = builder.buffers.declarations[0..builder.declarations_count],
            .references = builder.buffers.references[0..builder.references_count],
            .reference_names = builder.buffers.reference_names[0..names_used],
            .tables = unit_tables.slice(&builder.buffers.tables, builder.table_counts),
        };
    }
};

const testing = std.testing;

/// Buffers for the tests below: room for a source of `source_bytes_max` bytes.
const TestStorage = struct {
    const source_bytes_max = 64;
    const lengths: UnitLengths = .of(source_bytes_max);

    string_bytes: [lengths.string_bytes]u8 = undefined,
    string_ends: [lengths.strings]u32 = undefined,
    string_slots: [lengths.string_slots()]u32 = undefined,
    positions: [lengths.positions]Position = undefined,
    diagnostics: [diagnostics_max]Diagnostic = undefined,
    declarations: [lengths.declarations]Declaration = undefined,
    references: [lengths.references]Reference = undefined,
    reference_names: [lengths.reference_names]StringId = undefined,
    tables: unit_tables.Storage(lengths.tables) = undefined,

    fn buffers(storage: *TestStorage) Buffers {
        return .{
            .string_bytes = &storage.string_bytes,
            .string_ends = &storage.string_ends,
            .string_slots = &storage.string_slots,
            .positions = &storage.positions,
            .diagnostics = &storage.diagnostics,
            .declarations = &storage.declarations,
            .references = &storage.references,
            .reference_names = &storage.reference_names,
            .tables = unit_tables.buffers_of(&storage.tables, lengths.tables),
        };
    }
};

var test_storage: TestStorage = .{};

test "a unit holds its path, its source's hash and size, and its positions" {
    const source = "var coins = 7\n";
    const buffers = test_storage.buffers();
    try testing.expect(buffers.fit(.of(source.len)));
    var builder: Builder = try .init(buffers, "story.krt", source);
    const at = try builder.add_position(.{ .offset = 4, .line = 1, .column = 5 });
    const unit = builder.unit();
    try testing.expectEqualStrings("story.krt", unit.path_text());
    try testing.expectEqual(std.hash.Wyhash.hash(0, source), unit.source_hash);
    try testing.expectEqual(@as(u32, 14), unit.source_bytes);
    try testing.expectEqual(@as(u32, 5), unit.position(at).column);
}

test "a full position buffer and a long path are errors" {
    var buffers = test_storage.buffers();
    buffers.positions = test_storage.positions[0..1];
    var builder: Builder = try .init(buffers, "a.krt", "x");
    _ = try builder.add_position(.{ .offset = 0, .line = 1, .column = 1 });
    const second = builder.add_position(.{ .offset = 1, .line = 1, .column = 2 });
    try testing.expectError(error.PositionBufferFull, second);
    const long: [path_bytes_max + 1]u8 = @splat('a');
    try testing.expectError(error.PathTooLong, Builder.init(buffers, &long, "x"));
}

test "diagnostics stay in source order, the whole file's first, and past the cap are counted" {
    const source = "a\nbb\nccc\n";
    var builder: Builder = try .init(test_storage.buffers(), "a.krt", source);
    const late = try builder.add_position(.{ .offset = 5, .line = 3, .column = 1 });
    const early = try builder.add_position(.{ .offset = 2, .line = 2, .column = 1 });
    try builder.add_diagnostic(.syntax, late, "late");
    try builder.add_diagnostic(.syntax, early, "early");
    try builder.add_diagnostic(.syntax, early, "early, second");
    try builder.add_diagnostic(.too_dense, .none, "the file");
    const unit = builder.unit();
    const expected = [_][]const u8{ "the file", "early", "early, second", "late" };
    for (expected, unit.diagnostics) |message, diagnostic| {
        try testing.expectEqualStrings(message, unit.strings.get(diagnostic.message));
    }
    try testing.expectEqual(DiagnosticCode.too_dense, unit.diagnostics[0].code_of());

    for (unit.diagnostics.len..diagnostics_max + 3) |_| {
        try builder.add_diagnostic(.syntax, early, "more");
    }
    try testing.expectEqual(@as(usize, diagnostics_max), builder.unit().diagnostics.len);
    try testing.expectEqual(@as(u32, 3), builder.unit().diagnostics_dropped);
}

test "a position fits a source when its line and column can stand at its offset" {
    try testing.expect((Position{ .offset = 0, .line = 1, .column = 1 }).fits(0));
    try testing.expect(!(Position{ .offset = 1, .line = 1, .column = 1 }).fits(0));
    try testing.expect(!(Position{ .offset = 0, .line = 0, .column = 1 }).fits(5));
    try testing.expect(!(Position{ .offset = 2, .line = 4, .column = 1 }).fits(5));
}

test "a declaration stands in the folder or in one before it that holds its kind" {
    const source = "area a\n    cue b\nend area\n";
    var buffers = test_storage.buffers();
    buffers.declarations = test_storage.declarations[0..2];
    var builder: Builder = try .init(buffers, "a.krt", source);
    const at = try builder.add_position(.{ .offset = 5, .line = 1, .column = 6 });
    const area = try builder.add_declaration(.area, "a", .none, at);
    const cue = try builder.add_declaration(.cue, "b", area, at);
    try testing.expectEqual(@as(u32, 1), cue.to_int());
    const third = builder.add_declaration(.variable, "c", area, at);
    try testing.expectError(error.DeclarationBufferFull, third);
    const unit = builder.unit();
    try testing.expectEqual(DeclarationKind.cue, unit.declarations[1].kind_of());
    try testing.expectEqualStrings("b", unit.strings.get(unit.declarations[1].name));

    try testing.expect(DeclarationKind.variable.may_stand_in(null));
    try testing.expect(DeclarationKind.variable.may_stand_in(.character));
    try testing.expect(!DeclarationKind.variable.may_stand_in(.cue));
    try testing.expect(DeclarationKind.option.may_stand_in(.area));
    try testing.expect(!DeclarationKind.option.may_stand_in(.cue));
    try testing.expect(!DeclarationKind.item.may_stand_in(null));
    try testing.expect(DeclarationKind.parameter.may_stand_in(.routine));
}
