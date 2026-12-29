//! A unit's structure tables (M2.6): the flat records the runtime and the card table (spec
//! §11.6) read, one table per construct, for the whole language. A record names the
//! declaration of its construct (unit.zig), the records of its parts by index ranges, and its
//! code by a `CodeRange`, and its lines by their messages.
//!
//! `Table` lists them: the unit's `tables`, its buffers, their lengths, the image's sections and
//! the tests' storage all follow from it, so a table is its record type, the pass that fills it
//! (unit_structure.zig), its load checks and its dump lines.
//!
//! Records are written in node order, children before their parents, so a record's parts exist
//! when it is written, and the parts of one owner are contiguous.

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("core").limits;
const unit_module = @import("unit.zig");
const memory_carver = @import("memory_carver.zig");

const DeclarationIndex = unit_module.DeclarationIndex;
const PositionIndex = unit_module.PositionIndex;
const ReferenceIndex = unit_module.ReferenceIndex;
const StringId = unit_module.StringId;

/// A record index's word where there is no record.
pub const no_record: u32 = std.math.maxInt(u32);

/// Records `start` to `start + count` of another table.
pub const Range = extern struct {
    start: u32,
    count: u32,

    pub const empty: Range = .{ .start = 0, .count = 0 };

    pub fn fits(range: Range, length: usize) bool {
        return range.start <= length and range.count <= length - range.start;
    }
};

/// A piece of the unit's code (unit_instructions.zig); empty is `{0, 0}`.
pub const CodeRange = extern struct {
    start: u32,
    count: u32,

    pub const empty: CodeRange = .{ .start = 0, .count = 0 };

    pub fn is_empty(range: CodeRange) bool {
        return range.start == 0 and range.count == 0;
    }
};

/// `var NAME = value` (spec §4.1), at folder scope, in an area or in a character.
pub const Variable = extern struct {
    declaration: DeclarationIndex,
    /// The starting value (§4.2).
    value: CodeRange,
};

/// `enum NAME: items` (spec §4.3).
pub const Enum = extern struct {
    declaration: DeclarationIndex,
    items: Range,
};

/// `.item [= value]`: its value is written, or the one before it plus one, from 1.
pub const Item = extern struct {
    declaration: DeclarationIndex,
    value: i32,
};

pub const FunctionFlags = packed struct(u32) {
    @"extern": bool,
    /// Its value is a table of arms, not one expression.
    table: bool,
    /// It is declared with `( … )`, so it is called with them; else it is read like a
    /// variable (spec §4.4.5).
    inputs: bool,
    unused: u29 = 0,
};

/// `function NAME [params] = value`, or with a table of arms (spec §4.4). Its parameters'
/// declarations follow its own.
pub const Function = extern struct {
    declaration: DeclarationIndex,
    flags: FunctionFlags,
    parameters_count: u32,
    /// The value, for a function without a table.
    value: CodeRange,
    /// A table's arms, which follow the arms of the function before; the last is `else:`.
    arms: Range,
};

/// `if C: value`, `else if C: value` or `else: value` in a function's table.
pub const Arm = extern struct {
    /// Where its line starts.
    position: PositionIndex,
    condition: CodeRange,
    value: CodeRange,
};

pub const RoutineFlags = packed struct(u32) {
    @"extern": bool,
    /// An extern routine's `@wait`: the game resumes it (spec §4.5).
    wait: bool,
    /// It has rows: an extern routine's are its fallback.
    body: bool,
    unused: u29 = 0,
};

/// `[extern] routine NAME [params] [@wait]` (spec §4.5). Its parameters' declarations follow
/// its own.
pub const Routine = extern struct {
    declaration: DeclarationIndex,
    flags: RoutineFlags,
    parameters_count: u32,
    body: CodeRange,
};

pub const CueFlags = packed struct(u32) {
    /// How often its rows run (spec §4.7): no word, once per visit.
    once: bool,
    again: bool,
    side: bool,
    unused: u29 = 0,
};

/// `cue NAME [once | again | side [again]]` in an area or a character (spec §4.7).
pub const Cue = extern struct {
    declaration: DeclarationIndex,
    flags: CueFlags,
    /// Its `needs` lines.
    conditions: Range,
    rows: CodeRange,
    /// Its options and joins, in source order.
    offers: Range,
};

pub const OptionFlags = packed struct(u32) {
    /// `say`, else `do`.
    say: bool,
    /// How often it is offered (spec §4.8): no word, once per visit.
    once: bool,
    again: bool,
    /// It has a title: a `do` without one is a fallback.
    title: bool,
    /// It has a refusal, `else: ROW`.
    refusal: bool,
    unused: u27 = 0,
};

/// `do` or `say` in a cue or an `ask` (spec §4.8). An option's record is written with its
/// cue's or ask's, so the options of one menu are contiguous and in the order offered.
pub const Option = extern struct {
    /// The option's name, or `none` for one without.
    declaration: DeclarationIndex,
    /// Where its `do` or `say` stands.
    position: PositionIndex,
    flags: OptionFlags,
    /// Its title's message, or `no_record` for a fallback.
    title: u32,
    /// An unnamed option's title as written, its source bytes trimmed, else the empty
    /// string: the stand-in for its line ID that keys it in a save (spec §8.11.2).
    title_source: StringId,
    /// Its `needs` and `wants` lines, in source order.
    conditions: Range,
    refusal: CodeRange,
    rows: CodeRange,
};

/// `ask … end ask` (spec §5.8): a row, which the row code names by its index.
pub const Ask = extern struct {
    position: PositionIndex,
    offers: Range,
};

pub const OfferKind = enum(u32) { option, join };

/// One entry of a cue's or an ask's menu: an option, or one side cue a `with` line joins
/// there (`with a, b` gives two).
pub const Offer = extern struct {
    /// An `OfferKind`, kept as a word so a loaded image's bytes are checked before they are
    /// read as one (`kind_of`).
    kind: u32,
    /// The option's record, or the `with` path's reference.
    index: u32,

    pub fn kind_of(offer: Offer) OfferKind {
        const kind = std.enums.fromInt(OfferKind, offer.kind);
        assert(kind != null);
        return kind.?;
    }
};

pub const ConditionKind = enum(u32) { needs, wants };

/// A `needs` or `wants` line of a cue or an option.
pub const Condition = extern struct {
    position: PositionIndex,
    /// A `ConditionKind`, kept as a word (`kind_of`).
    kind: u32,
    code: CodeRange,

    pub fn kind_of(condition: Condition) ConditionKind {
        const kind = std.enums.fromInt(ConditionKind, condition.kind);
        assert(kind != null);
        return kind.?;
    }
};

pub const AreaFlags = packed struct(u32) {
    /// A bark area (spec §8.8).
    bark: bool,
    /// Its play word: `@shuffle` or `@event` (spec §4.6).
    shuffle: bool,
    event: bool,
    unused: u29 = 0,
};

/// `area NAME [bark] [@shuffle | @event]` (spec §4.6). Its cues' records are written with it.
pub const Area = extern struct {
    declaration: DeclarationIndex,
    flags: AreaFlags,
    variables: Range,
    cues: Range,
};

/// `character NAME` (spec §4.9). Its cues' records are written with it.
pub const Character = extern struct {
    declaration: DeclarationIndex,
    /// The name line's message, `| Old Hilde`, or `no_record` when a syntax error left none.
    name: u32,
    /// Its `actor` line's record, or `no_record` for an offstage character.
    actor: u32,
    variables: Range,
    answers: Range,
    cues: Range,
};

/// A prop, `actor NAME "handle"`, or a character's `actor "handle"` (spec §4.9, §4.10).
pub const Actor = extern struct {
    declaration: DeclarationIndex,
    handle: StringId,
    /// The character whose actor it is, or `no_record` for a prop.
    character: u32,
};

/// `on EVENT [(key)]: a or b` (spec §4.11). Its areas follow the areas of the answer before.
pub const Answer = extern struct {
    declaration: DeclarationIndex,
    event: ReferenceIndex,
    /// The key's path or item, or `none` without a key.
    key: ReferenceIndex,
    /// The item after a key's path, `(board, .lantern)`, or `none`.
    key_item: ReferenceIndex,
    /// In `answer_areas`.
    areas: Range,
};

/// A tag at the top of `story.krt` (spec §3.7).
pub const StoryTag = extern struct {
    position: PositionIndex,
    /// Its text, a message.
    message: u32,
};

/// A NOTE among the story tags at the top of `story.krt` (spec §5.1.4): the story's own.
pub const StoryNote = extern struct {
    position: PositionIndex,
    /// Its text after `///`.
    text: StringId,
};

pub const MessageKind = enum(u32) {
    /// A PROSE line: narration, a spoken line, a character's name line or a function's value.
    text,
    /// An option's PROMPT.
    title,
    /// A TAG.
    tag,
};

/// One line of output (spec §9.1), the unit a translation replaces (§10.5): a PROSE, PROMPT or
/// TAG token's text, as pieces. A line's tags follow its own message, and its slots' code comes
/// before it, so the code of the rows that print it is never interrupted.
pub const Message = extern struct {
    /// A `MessageKind`, kept as a word (`kind_of`).
    kind: u32,
    position: PositionIndex,
    /// A spoken line's speaker (§5.2), or `none` for narration and anything not PROSE.
    speaker: ReferenceIndex,
    /// A spoken line's tone, or the empty string.
    tone: StringId,
    /// In `message_pieces`.
    pieces: Range,
    /// The messages of its tags (§5.1.2): the ones right after its own.
    tags: Range,
    /// Its NOTE lines (§5.1.4), in `notes`.
    notes: Range,
    /// The declaration whose line it is (spec §10.2.2): the cue, named option, character,
    /// function or routine, or `none` for the story's own tags.
    owner: DeclarationIndex,

    pub fn kind_of(message: Message) MessageKind {
        const kind = std.enums.fromInt(MessageKind, message.kind);
        assert(kind != null);
        return kind.?;
    }
};

/// What a piece of a message is, as line_text.zig's pieces (spec §2.3, §6.2).
pub const PieceKind = enum(u32) {
    /// Literal text, its escapes decoded.
    text,
    /// `{expr}`: its code leaves the value to print (§9.5). A marker, `{@pause(1)}`, too.
    value,
    /// `{if c: …`: its code leaves the condition; the choices follow.
    form_if,
    /// `{@plural(n): …`, `{@em: …`: its code leaves the arguments, `builtin` says which
    /// built-in and how many; the choices follow.
    form_builtin,
    /// A value or a form whose head a syntax error broke, or whose built-in is unknown: no
    /// code.
    broken,
    /// A `/` between two choices.
    separator,
    /// The `}` that closes a value or a form.
    close,
    /// A final `\` (§9.3).
    glue,
};

pub const MessagePiece = extern struct {
    /// A `PieceKind`, kept as a word (`kind_of`).
    kind: u32,
    /// A text piece's text, else the empty string.
    text: StringId,
    /// A value's or a form's code, else empty.
    code: CodeRange,
    /// A `form_builtin`'s `unit_instructions.BuiltinCall`, else 0.
    builtin: u32,
    /// An inline variation's site, else `no_record`.
    site: u32 = no_record,

    pub fn kind_of(piece: MessagePiece) PieceKind {
        const kind = std.enums.fromInt(PieceKind, piece.kind);
        assert(kind != null);
        return kind.?;
    }
};

/// A variation row or an inline variation (spec §5.7, §6.2), whose counter and shuffle
/// order the story's state keeps (§8.1.6): its built-in, `@stopping`, `@cycle`, `@shuffle`
/// or `@once`, its choices, 1 to 16, and the declaration that holds it: the innermost
/// variable, function, routine, character, cue or named option around it, or `none`. A save
/// keys a site by its holder's path and its place among the holder's sites (§8.11).
pub const VariationSite = extern struct {
    builtin: u32,
    choices: u32,
    holder: DeclarationIndex,
};

pub const Table = enum {
    variables,
    enums,
    items,
    functions,
    arms,
    routines,
    cues,
    options,
    asks,
    offers,
    conditions,
    areas,
    characters,
    actors,
    answers,
    /// Each answer's areas, in priority order: their references.
    answer_areas,
    story_tags,
    story_notes,
    messages,
    message_pieces,
    /// Each message's notes: their text after `///`.
    notes,
    variation_sites,
    /// The code (unit_instructions.zig): an opcode's byte, checked when loaded before it is
    /// read as an `Opcode`, and its operand, at the same index.
    code_opcodes,
    code_operands,

    pub fn Element(comptime table: Table) type {
        return switch (table) {
            .variables => Variable,
            .enums => Enum,
            .items => Item,
            .functions => Function,
            .arms => Arm,
            .routines => Routine,
            .cues => Cue,
            .options => Option,
            .asks => Ask,
            .offers => Offer,
            .conditions => Condition,
            .areas => Area,
            .characters => Character,
            .actors => Actor,
            .answers => Answer,
            .answer_areas => ReferenceIndex,
            .story_tags => StoryTag,
            .story_notes => StoryNote,
            .messages => Message,
            .message_pieces => MessagePiece,
            .notes => StringId,
            .variation_sites => VariationSite,
            .code_opcodes => u8,
            .code_operands => u32,
        };
    }

    /// The fewest source bytes per record of the densest input measured
    /// (unit_buffers_test.zig), or of the shortest record, when that is denser, each with
    /// what separates it from the next: `var a=1` and a newline, `enum a:.b`, `,.a`,
    /// `function a=1`, `else:1`, `extern routine a`, `cue a` with `end cue`, `do`, `ask` and
    /// `do` with `end ask`, `,a` in a `with` line, `needs a`, `area a` with `end area`,
    /// `character a` with its name line and `end character`, `actor "b"`, `on a:b`, ` or a`
    /// in an `on` line, `#a`, `|`, a `/` and a choice in `{@em:a/a}`, `///`, `{@once:a}`,
    /// and an instruction per byte, as `load`, `load`, `add` and `store` for `x+a`.
    fn record_bytes_densest(table: Table) u32 {
        return switch (table) {
            .variables, .conditions => 8,
            .enums => 10,
            .items, .options, .story_tags => 3,
            .functions => 13,
            .arms, .answers => 7,
            .routines => 17,
            .cues => 14,
            .asks => 15,
            .areas => 16,
            .characters => 29,
            .actors => 10,
            .offers, .messages => 2,
            .answer_areas => 5,
            .notes, .story_notes => 4,
            .variation_sites => 9,
            .message_pieces, .code_opcodes, .code_operands => 1,
        };
    }
};

pub const tables = std.enums.values(Table);

/// A struct with a slice field per table, of its records: const for a unit, else its buffers.
fn TablesOf(comptime constant: bool) type {
    var types: [tables.len]type = undefined;
    for (tables, &types) |table, *field_type| {
        field_type.* = if (constant) []const table.Element() else []table.Element();
    }
    return @Struct(.auto, null, std.meta.fieldNames(Table), &types, &@splat(.{}));
}

/// A unit's tables.
pub const Tables = TablesOf(true);
/// The caller's storage for a unit's tables, each at least its `Lengths` long.
pub const Buffers = TablesOf(false);
/// Each table's length, or the count of its records so far.
pub const Lengths = std.EnumArray(Table, u32);

/// How many records a source of `source_bytes` bytes can need in each table: twice as many
/// as the densest input measured.
pub fn lengths_of(source_bytes: u32) Lengths {
    assert(source_bytes <= limits.file_bytes_max);
    var lengths: Lengths = .initFill(0);
    for (tables) |table| {
        // Twice the densest input's records, as parser.BufferLengths: the margin for inputs
        // denser than any measured, which fill a buffer and are a diagnostic, not a crash.
        const records = 2 * source_bytes / table.record_bytes_densest();
        lengths.set(table, records + unit_module.UnitLengths.base);
    }
    assert(lengths.get(.items) >= lengths.get(.enums));
    return lengths;
}

pub fn fit(buffers: *const Buffers, lengths: Lengths) bool {
    inline for (tables) |table| {
        if (@field(buffers, @tagName(table)).len < lengths.get(table)) return false;
    }
    return true;
}

/// Each table's first `counts` records.
pub fn slice(buffers: *const Buffers, counts: Lengths) Tables {
    var result: Tables = undefined;
    inline for (tables) |table| {
        const buffer = @field(buffers, @tagName(table));
        assert(counts.get(table) <= buffer.len);
        @field(result, @tagName(table)) = buffer[0..counts.get(table)];
    }
    return result;
}

/// Static storage for the tables of a source of up to `lengths`: a struct with an array field
/// per table.
pub fn Storage(comptime lengths: Lengths) type {
    var types: [tables.len]type = undefined;
    for (tables, &types) |table, *field_type| {
        field_type.* = [lengths.get(table)]table.Element();
    }
    return @Struct(.auto, null, std.meta.fieldNames(Table), &types, &@splat(.{}));
}

/// `storage`'s arrays, each cut to `lengths`.
/// Each table's buffer at exactly its length, cut from `carver`.
pub fn carve(carver: *memory_carver.Carver, lengths: Lengths) Buffers {
    var result: Buffers = undefined;
    inline for (tables) |table| {
        const buffer = carver.take(table.Element(), lengths.get(table));
        assert(carver.counting or buffer.len == lengths.get(table));
        @field(result, @tagName(table)) = buffer;
    }
    return result;
}

pub fn buffers_of(storage: anytype, lengths: Lengths) Buffers {
    var result: Buffers = undefined;
    inline for (tables) |table| {
        const array = &@field(storage, @tagName(table));
        assert(lengths.get(table) <= array.len);
        @field(result, @tagName(table)) = array[0..lengths.get(table)];
    }
    return result;
}

comptime {
    for (tables) |table| {
        const Record = table.Element();
        switch (@typeInfo(Record)) {
            .@"struct" => |info| assert(info.layout == .@"extern" and @sizeOf(Record) % 4 == 0),
            .@"enum" => |info| assert(info.tag_type == u32),
            .int => |info| assert(info.signedness == .unsigned),
            else => unreachable,
        }
    }
}
