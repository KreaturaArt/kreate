//! A text template's text (spec §3.6.11): lines of text whose inline forms read the slots of
//! the struct its field's marker names. Each line goes through the second scanner
//! (line_text.zig) as a text line does; `read_head` reads the code of each inline form, which
//! is one of a few shapes and no expression, so a template is read again wherever it is
//! checked or rendered, and no compiled form of it is kept.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const kreate_data = @import("kreate_data");
const line_text = @import("line_text.zig");
const story_documents = @import("story_documents.zig");
const story_paths = @import("story_paths.zig");
const story_resolve = @import("story_resolve.zig");
const story_tree = @import("story_tree.zig");
const tokenizer_module = @import("tokenizer.zig");

const Documents = story_documents.Documents;
const KeyedMap = story_documents.KeyedMap;
const Language = core.Language;
const MarkerKind = kreate_data.schema.MarkerKind;
const Member = kreate_data.schema.Member;
const Piece = line_text.Piece;
const Read = @import("story_data.zig").Read;
const Schema = kreate_data.schema.Schema;
const Target = story_tree.Target;
const TypeTag = kreate_data.schema.TypeTag;
const Token = tokenizer_module.Token;
const Tree = story_tree.Tree;
const message_bytes_max = @import("story_diagnostics.zig").message_bytes_max;
const no_node = kreate_data.document.none;
const none = story_tree.none;

/// What a value slot may take in a LIMIT, in code points: a number, and `false`.
const number_length = 4;
const truth_length = 5;

/// The slots a template may read.
pub const Slots = struct {
    tree: *const Tree,
    documents: *const Documents,
    /// The data file whose schema declares them, and the struct whose fields they are.
    data_file: u32,
    declaration: u32,
    /// The document that is to take the data file's place, if one is, before it does.
    replaced: ?*const Read = null,

    /// Data file `data_file` as the slots' items are read from it.
    fn read_of(slots: *const Slots, data_file: u32) *const Read {
        if (slots.replaced) |own| if (data_file == slots.data_file) return own;
        return &slots.documents.reads[data_file].?;
    }

    pub fn schema(slots: *const Slots) *const Schema {
        const found = &slots.documents.reads[slots.data_file].?.schema;
        assert(found.declarations[slots.declaration].holds_slots);
        return found;
    }

    /// The slot named `name`, as a member of the schema.
    pub fn find(slots: *const Slots, name: []const u8) ?u32 {
        return slots.schema().find_member(slots.declaration, name);
    }

    pub fn member(slots: *const Slots, slot: u32) Member {
        return slots.schema().members[slot];
    }

    pub fn tag_of(slots: *const Slots, slot: u32) TypeTag {
        return slots.schema().types[slots.member(slot).type].tag;
    }

    /// The keyed map whose entries the item slot's items are, or null if none is.
    pub fn map_of(slots: *const Slots, slot: u32) ?KeyedMap {
        const marker = slots.member(slot).marker;
        assert(marker.kind == .item);
        return slots.documents.map_named(slots.tree, marker.name);
    }

    /// What `name` names of the path of a data file: after `outer`, or as its first name,
    /// which is seen from the folder of the template's file (§3.4.1).
    pub fn step_path(slots: *const Slots, outer: ?Target, name: []const u8) ?Target {
        const tree = slots.tree;
        const id = tree.find_string(name) orelse return null;
        const from = outer orelse {
            const folder = tree.data_files[slots.data_file].folder;
            return story_resolve.find_visible(tree, folder, none, id);
        };
        return tree.find(story_resolve.namespace_inside(tree, from) orelse return null, id);
    }

    /// The struct that the entries of the data file's map are, or null for a document that is
    /// no such map.
    pub fn row_of(slots: *const Slots, data_file: u32) ?u32 {
        const table = &slots.documents.reads[data_file].?.schema;
        const root = table.types[table.root_type];
        if (root.tag != .map) return null;
        const entry = table.types[root.child];
        if (entry.tag != .named) return null;
        return if (table.declarations[entry.child].kind == .@"struct") entry.child else null;
    }
};

/// An item slot's step into its item's entry: a field of the keyed map's schema.
pub const Step = struct { slot: u32, map: KeyedMap, member: u32 };

/// What a grammar table has for an item slot's item: a field of an entry of the map that is the
/// whole of a data file.
pub const Cell = struct { slot: u32, data_file: u32, member: u32 };

/// What an inline form reads. A slot is a member of the schema that declares it.
pub const Head = union(enum) {
    /// `{damage}`: a `bool`, `int`, `float` or `bytes` slot.
    value: u32,
    /// `{summons.name}`: a field marked `kreate: text`.
    step: Step,
    /// `{@plural_of(count, summons.plural)}`: a field marked `kreate: plural`.
    plural_of: struct { number: u32, step: Step },
    /// `{@field(grammar, summons, "accusative")}`: an unmarked text.
    cell: Cell,
    /// `{if burns: …}`, `{if not burns: …}`: a `bool` slot.
    condition: struct { slot: u32, negated: bool },
    /// `{@plural(draws): …}`: an `int` slot.
    plural: u32,
    emphasis,
    /// `{@style(.loud): …}`: the item's name.
    style: []const u8,
};

pub const Invalid = error{TemplateInvalid};

/// Where a template breaks a rule, and which.
pub const Fault = struct {
    /// The byte of the text.
    offset: u32 = 0,
    buffer: [message_bytes_max]u8 = undefined,
    length: u32 = 0,

    pub fn message(fault: *const Fault) []const u8 {
        return fault.buffer[0..fault.length];
    }

    fn set(fault: *Fault, offset: u32, comptime format: []const u8, arguments: anytype) Invalid {
        fault.offset = offset;
        var writer: std.Io.Writer = .fixed(&fault.buffer);
        // A name is cut where the message is full.
        writer.print(format, arguments) catch {};
        fault.length = @intCast(writer.end);
        assert(fault.length > 0);
        return error.TemplateInvalid;
    }
};

/// What the code of an inline form waits for, for the completion of `kreate lsp`.
pub const Wanted = union(enum) {
    none,
    /// Anything that a form starts with.
    head,
    /// A `bool` slot, or a `not` unless it is there.
    truth: struct { is_negated: bool },
    /// An `int` slot.
    number,
    /// An item slot with a field marked `kreate: plural`.
    counted,
    /// The path of a data file, or its next name.
    table,
    /// An item slot.
    item,
    /// An item, a style.
    style,
};

/// A template's text, line by line.
pub const Lines = struct {
    text: []const u8,
    /// Where the next line starts, or null after the last.
    next_start: ?u32 = 0,

    pub const Span = struct { start: u32, end: u32 };

    pub fn next(lines: *Lines) ?Span {
        const start = lines.next_start orelse return null;
        assert(start <= lines.text.len);
        const found = std.mem.indexOfScalarPos(u8, lines.text, start, '\n');
        const end: u32 = @intCast(found orelse lines.text.len);
        lines.next_start = if (found == null) null else end + 1;
        return .{ .start = start, .end = end };
    }
};

/// One line of a template, scanned: its own copy, as a text line's token.
pub const Line = struct {
    source: [1 + limits.text_value_bytes_max]u8,
    pieces_buffer: [limits.line_token_bytes_max]Piece,
    pieces: []const Piece,
    /// Where it starts in the text.
    start: u32,

    /// Keeps `text`, the beginning of a line that isn't whole, and gives the copy.
    pub fn copy(line: *Line, text: []const u8) []const u8 {
        assert(text.len <= limits.text_value_bytes_max);
        line.source[0] = '|';
        @memcpy(line.source[1..][0..text.len], text);
        line.pieces = &.{};
        line.start = 0;
        return line.source[0 .. 1 + text.len];
    }

    /// Scans the line `span` of `text`.
    pub fn scan(line: *Line, text: []const u8, span: Lines.Span, fault: *Fault) Invalid!void {
        assert(span.start <= span.end and span.end <= text.len);
        assert(text.len <= limits.text_value_bytes_max);
        const bytes = text[span.start..span.end];
        for (bytes, span.start..) |byte, offset| {
            if (byte >= ' ' and byte != 0x7f) continue;
            const reason = "a tab or another control character in a text template";
            return fault.set(@intCast(offset), reason, .{});
        }
        line.source[0] = '|';
        @memcpy(line.source[1..][0..bytes.len], bytes);
        line.start = span.start;
        const end: u32 = @intCast(1 + bytes.len);
        // A tag's text has no glue either.
        const result = line_text.scan(line.source[0..end], 0, end, .tag, &line.pieces_buffer);
        if (result.@"error") |failure| {
            const reason = switch (failure.kind) {
                .glue_not_allowed => "a text template has no glue: write '\\\\' for a backslash",
                else => failure.kind.message(),
            };
            return fault.set(line.offset_of(failure.offset), "{s}", .{reason});
        }
        line.pieces = result.pieces;
    }

    /// The byte of the text at `index` of the copy.
    pub fn offset_of(line: *const Line, index: u32) u32 {
        return line.start + (index -| 1);
    }

    /// A text piece's words, as they print: a choice's without the spaces around it.
    pub fn words(line: *const Line, position: usize, in_form: bool, buffer: []u8) []const u8 {
        const decoded = line_text.decode_text(&line.source, line.pieces[position], buffer);
        return if (in_form) line_text.trim_choice(line.pieces, position, decoded) else decoded;
    }
};

/// Reads the code of the inline form whose head is `piece` of `line`.
pub fn read_head(slots: *const Slots, line: *const Line, piece: Piece, fault: *Fault) Invalid!Head {
    assert(piece.tag == .expression_head or piece.tag == .form_head);
    var reader: HeadReader = .{
        .slots = slots,
        .line = line,
        .fault = fault,
        .tokenizer = .init_at(line.source[0..piece.end], piece.start),
        .token = undefined,
    };
    reader.token = reader.tokenizer.next();
    const head = if (piece.tag == .form_head) try reader.form() else try reader.value();
    if (reader.token.tag != .end_of_file) return reader.refuse_form();
    return head;
}

/// What may stand at `end` of `line`, in the code of the inline form that starts at `start`.
pub fn wanted_in(slots: *const Slots, line: *const Line, start: u32, end: u32) Wanted {
    assert(start <= end);
    var fault: Fault = .{};
    var reader: HeadReader = .{
        .slots = slots,
        .line = line,
        .fault = &fault,
        .tokenizer = .init_at(line.source[0..end], start),
        .token = undefined,
    };
    reader.token = reader.tokenizer.next();
    const first = reader.token;
    if (first.tag == .end_of_file) return .head;
    const is_value = first.tag == .identifier or
        std.mem.eql(u8, reader.text(first), "@plural_of") or
        std.mem.eql(u8, reader.text(first), "@field");
    // It is read to the end if it is whole, and so waits for nothing.
    const head = if (is_value) reader.value() else reader.form();
    if (head) |_| return .none else |_| {}
    return if (reader.token.tag == .end_of_file) reader.wanted else .none;
}

const HeadReader = struct {
    slots: *const Slots,
    line: *const Line,
    fault: *Fault,
    tokenizer: tokenizer_module.Tokenizer,
    token: Token,
    /// What `token` was to be, where a completion has something for it.
    wanted: Wanted = .none,

    fn text(reader: *const HeadReader, token: Token) []const u8 {
        return reader.line.source[token.start..token.end];
    }

    fn take(reader: *HeadReader, tag: tokenizer_module.Tag) Invalid!Token {
        const token = reader.token;
        if (token.tag != tag) return reader.refuse_form();
        reader.token = reader.tokenizer.next();
        reader.wanted = .none;
        return token;
    }

    fn refuse(
        reader: *const HeadReader,
        token: Token,
        comptime format: []const u8,
        arguments: anytype,
    ) Invalid {
        return reader.fault.set(reader.line.offset_of(token.start), format, arguments);
    }

    fn refuse_form(reader: *const HeadReader) Invalid {
        return reader.refuse(reader.token, "a text template holds only '{{slot}}', " ++
            "'{{slot.field}}', and the forms 'if', '@plural', '@plural_of', '@field', " ++
            "'@em' and '@style'", .{});
    }

    fn form(reader: *HeadReader) Invalid!Head {
        if (reader.token.tag == .keyword_if) {
            _ = try reader.take(.keyword_if);
            const negated = reader.token.tag == .keyword_not;
            if (negated) _ = try reader.take(.keyword_not);
            reader.wanted = .{ .truth = .{ .is_negated = negated } };
            const slot = try reader.slot_of(.bool, "'if' asks a bool slot");
            return .{ .condition = .{ .slot = slot, .negated = negated } };
        }
        if (reader.token.tag != .builtin) return reader.refuse_form();
        const name = reader.text(reader.token);
        if (std.mem.eql(u8, name, "@em")) {
            _ = try reader.take(.builtin);
            return .emphasis;
        }
        const is_plural = std.mem.eql(u8, name, "@plural");
        if (!is_plural and !std.mem.eql(u8, name, "@style")) return reader.refuse_form();
        _ = try reader.take(.builtin);
        _ = try reader.take(.paren_left);
        reader.wanted = if (is_plural) .number else .style;
        const head: Head = if (is_plural)
            .{ .plural = try reader.slot_of(.int, "'@plural' counts an int slot") }
        else
            .{ .style = try reader.style() };
        _ = try reader.take(.paren_right);
        return head;
    }

    /// `.loud`, an item of the story.
    fn style(reader: *HeadReader) Invalid![]const u8 {
        const token = try reader.take(.dot_name);
        const name = reader.text(token)[1..];
        const tree = reader.slots.tree;
        if (tree.find_string(name)) |id| {
            const found = tree.find(.items, id);
            if (found != null and found.?.kind == .declaration and
                tree.declarations[found.?.index].kind == .item)
            {
                // The tree's own: the line's copy goes.
                return tree.strings.get(tree.declarations[found.?.index].name);
            }
        }
        return reader.refuse(token, "'.{s}' names no item", .{name});
    }

    fn value(reader: *HeadReader) Invalid!Head {
        if (reader.token.tag == .builtin) {
            const name = reader.text(reader.token);
            if (std.mem.eql(u8, name, "@field")) return .{ .cell = try reader.cell() };
            if (!std.mem.eql(u8, name, "@plural_of")) return reader.refuse_form();
            _ = try reader.take(.builtin);
            _ = try reader.take(.paren_left);
            reader.wanted = .number;
            const number = try reader.slot_of(.int, "'@plural_of' counts an int slot");
            _ = try reader.take(.comma);
            reader.wanted = .counted;
            const token = try reader.take(.identifier);
            const step_found = try reader.step(token, .plural);
            _ = try reader.take(.paren_right);
            return .{ .plural_of = .{ .number = number, .step = step_found } };
        }
        const token = try reader.take(.identifier);
        if (reader.token.tag == .dot_name) return .{ .step = try reader.step(token, .text) };
        const slot = try reader.find_slot(token);
        if (reader.slots.tag_of(slot) == .any) {
            return reader.refuse(token, "'{s}' is an item: print a field of its entry, as " ++
                "in '{{{s}.name}}'", .{ reader.text(token), reader.text(token) });
        }
        return .{ .value = slot };
    }

    fn find_slot(reader: *const HeadReader, token: Token) Invalid!u32 {
        const slots = reader.slots;
        const name = reader.text(token);
        return slots.find(name) orelse reader.refuse(token, "'{s}' is no slot of '{s}'", .{
            name, slots.schema().declaration_name(slots.declaration),
        });
    }

    fn slot_of(reader: *HeadReader, tag: TypeTag, comptime rule: []const u8) Invalid!u32 {
        const token = try reader.take(.identifier);
        const slot = try reader.find_slot(token);
        if (reader.slots.tag_of(slot) == tag) return slot;
        return reader.refuse(token, rule ++ ", and '{s}' isn't one", .{reader.text(token)});
    }

    /// `summons.name`, after `summons`: a field of its item's entry, marked `kind`.
    fn step(reader: *HeadReader, slot_token: Token, kind: MarkerKind) Invalid!Step {
        assert(kind == .text or kind == .plural);
        const slots = reader.slots;
        const slot = try reader.find_slot(slot_token);
        const token = try reader.take(.dot_name);
        const name = reader.text(token)[1..];
        if (slots.tag_of(slot) != .any) {
            return reader.refuse(slot_token, "'{s}' is no item, so it has no '{s}'", .{
                reader.text(slot_token), name,
            });
        }
        // The link found that the enum has a map.
        const map = slots.map_of(slot) orelse return reader.refuse_form();
        const schema = &slots.documents.reads[map.data_file].?.schema;
        const entry = schema.types[map.entry_type];
        if (entry.tag != .named or schema.declarations[entry.child].kind != .@"struct") {
            return reader.refuse(slot_token, "an item of '{s}' has no fields", .{
                slots.member(slot).marker.name,
            });
        }
        const member = schema.find_member(entry.child, name) orelse
            return reader.refuse(token, "'{s}' is not a field of '{s}'", .{
                name, schema.declaration_name(entry.child),
            });
        if (schema.members[member].marker.kind != kind) {
            return reader.refuse(token, "'{s}' isn't marked 'kreate: {t}'", .{ name, kind });
        }
        return .{ .slot = slot, .map = map, .member = member };
    }

    /// `@field(grammar, summons, "accusative")`.
    fn cell(reader: *HeadReader) Invalid!Cell {
        const slots = reader.slots;
        _ = try reader.take(.builtin);
        _ = try reader.take(.paren_left);
        const data_file = try reader.table();
        _ = try reader.take(.comma);
        reader.wanted = .item;
        const slot = try reader.slot_of(.any, "'@field' looks up the item of an item slot");
        _ = try reader.take(.comma);
        var token = try reader.take(.string);
        // The name in the quotes.
        token.start += 1;
        token.end -= 1;
        const name = reader.text(token);
        const schema = &slots.documents.reads[data_file].?.schema;
        const row = slots.row_of(data_file).?;
        const member = schema.find_member(row, name) orelse
            return reader.refuse(token, "'{s}' is not a field of '{s}'", .{
                name, schema.declaration_name(row),
            });
        const is_text = schema.types[schema.members[member].type].tag == .bytes;
        if (!is_text or schema.members[member].marker.kind != .none) {
            return reader.refuse(token, "'{s}' isn't an unmarked 'bytes', which '@field' " ++
                "prints", .{name});
        }
        _ = try reader.take(.paren_right);
        return .{ .slot = slot, .data_file = data_file, .member = member };
    }

    /// The path of a data file whose document is a map of structs.
    fn table(reader: *HeadReader) Invalid!u32 {
        const slots = reader.slots;
        reader.wanted = .table;
        const first = reader.token;
        _ = try reader.take(.identifier);
        var found = slots.step_path(null, reader.text(first));
        var end = first.end;
        // Each step is a byte long at least.
        for (first.end..reader.line.source.len) |_| {
            const token = reader.token;
            if (token.tag != .dot_name) break;
            _ = try reader.take(.dot_name);
            end = token.end;
            found = slots.step_path(found orelse break, reader.text(token)[1..]);
        }
        const path = reader.line.source[first.start..end];
        const target = found orelse return reader.refuse(first, "'{s}' names nothing", .{path});
        if (target.kind != .data_file) {
            return reader.refuse(first, "'{s}' is no data file", .{path});
        }
        if (slots.documents.reads[target.index] == null) {
            return reader.refuse(first, "the data file '{s}' can't be read", .{path});
        }
        if (slots.row_of(target.index) == null) {
            return reader.refuse(first, "'{s}' isn't a map of structs", .{path});
        }
        return target.index;
    }
};

/// A text of the story's data: where its value stands.
pub const TextPlace = struct { data_file: u32, node: u32 };

/// A language's texts of data, each form of one.
pub const Translated = std.AutoHashMapUnmanaged(TextPlace, []const []const u8);

/// What a template is held to beside its slots.
pub const Rules = struct {
    /// Its own, which says how many forms a plural has.
    language: Language,
    /// Its marker's, 0 for none.
    limit: u32,
    /// The item texts it may print, but for those that are the source's.
    translated: *const Translated = &.empty,
    /// The language's own data files, by the story's: null, or beyond the end, for one that is
    /// the source's.
    overlays: []const ?Read = &.{},
};

/// Checks `text` against §3.6.11: each form, a plural's choices, and the LIMIT.
pub fn check(
    slots: *const Slots,
    rules: *const Rules,
    text: []const u8,
    fault: *Fault,
) Invalid!void {
    assert(text.len <= limits.text_value_bytes_max);
    const limit = rules.limit;
    var checker: Checker = .{ .slots = slots, .rules = rules, .fault = fault };
    var length: u32 = 0;
    var lines: Lines = .{ .text = text };
    var line: Line = undefined;
    while (lines.next()) |span| {
        // A line break is a code point too.
        length += @intFromBool(span.start > 0);
        try line.scan(text, span, fault);
        length += try checker.check_line(&line, limit > 0);
    }
    if (limit == 0 or length <= limit) return;
    return fault.set(0, "{d} code points at its longest, the limit is {d}", .{ length, limit });
}

const Open = struct { head: Head, at: u32, choices: u32, before: u32, longest: u32 };

const Checker = struct {
    slots: *const Slots,
    rules: *const Rules,
    fault: *Fault,

    /// The line's longest text, in code points; a field's longest text only if `measures`.
    fn check_line(checker: *Checker, line: *const Line, measures: bool) Invalid!u32 {
        var open: core.BoundedStack(Open, line_text.inline_depth_max) = .{};
        var count: u32 = 0;
        for (line.pieces, 0..) |piece, position| {
            switch (piece.tag) {
                .text => {
                    var buffer: [limits.line_token_bytes_max]u8 = undefined;
                    const words = line.words(position, !open.is_empty(), &buffer);
                    count += length_of(words);
                },
                .expression_head, .form_head => {
                    const head = try read_head(checker.slots, line, piece, checker.fault);
                    if (head == .cell) try checker.check_keys(line, piece, head.cell);
                    // The scan found no deeper.
                    open.push(.{
                        .head = head,
                        .at = line.offset_of(piece.start),
                        .choices = 1,
                        .before = count,
                        .longest = 0,
                    }) catch unreachable;
                    count = if (measures) longest_of(checker, head) else 0;
                },
                .choice_separator => {
                    const top = open.top().?;
                    top.longest = @max(top.longest, count);
                    top.choices += 1;
                    count = 0;
                },
                .close => {
                    const top = open.pop().?;
                    count = top.before + @max(top.longest, count);
                    try checker.check_choices(&top);
                },
                .glue => unreachable,
            }
        }
        assert(open.is_empty());
        return count;
    }

    /// The table has an entry for each item of the slot's enum: a host may give any of them.
    fn check_keys(checker: *Checker, line: *const Line, piece: Piece, cell: Cell) Invalid!void {
        const slots = checker.slots;
        const map = slots.map_of(cell.slot).?;
        const document = &slots.read_of(cell.data_file).document;
        const root = kreate_data.document.Document.root;
        const tree = slots.tree;
        const enum_declaration = map.enum_declaration;
        const item = story_paths.missing_item(tree, enum_declaration, document, root) orelse return;
        return checker.fault.set(line.offset_of(piece.start), "'{s}' has no entry for the item " ++
            "'{s}' of '{s}'", .{
            tree.strings.get(tree.data_files[cell.data_file].name),
            item,
            slots.member(cell.slot).marker.name,
        });
    }

    fn check_choices(checker: *Checker, open: *const Open) Invalid!void {
        const forms = checker.rules.language.forms_count();
        const choices = open.choices;
        const fault = checker.fault;
        switch (open.head) {
            .value, .step, .plural_of, .cell => assert(choices == 1),
            .condition => if (choices > 2) return fault.set(open.at, "'if' has one text or " ++
                "two, not {d}: '\\/' is a slash", .{choices}),
            .plural => if (choices != forms) return fault.set(open.at, "'@plural' has {d} " ++
                "form{s}, and the language has {d}", .{
                choices, if (choices == 1) "" else "s", forms,
            }),
            .emphasis, .style => if (choices != 1) return fault.set(open.at, "a marked text " ++
                "is one, not {d}: '\\/' is a slash", .{choices}),
        }
    }
};

fn length_of(text: []const u8) u32 {
    // The document is UTF-8, and a piece ends at an ASCII byte.
    return @intCast(std.unicode.utf8CountCodepoints(text) catch unreachable);
}

/// The most code points `head` prints by itself.
fn longest_of(checker: *const Checker, head: Head) u32 {
    return switch (head) {
        .value => |slot| switch (checker.slots.tag_of(slot)) {
            .int, .float => number_length,
            .bool => truth_length,
            .bytes => 0,
            .any, .slice, .map, .named => unreachable,
        },
        .step => |step| longest_field(checker, step),
        .plural_of => |found| longest_field(checker, found.step),
        .cell => |cell| longest_cell(checker, cell),
        .condition, .plural, .emphasis, .style => 0,
    };
}

/// The longest text that `step` prints of any item.
fn longest_field(checker: *const Checker, step: Step) u32 {
    const slots = checker.slots;
    const read = slots.read_of(step.map.data_file);
    const document = &read.document;
    const name = read.schema.member_name(step.member);
    const tree = slots.tree;
    const enum_name = tree.strings.get(tree.declarations[step.map.enum_declaration].name);
    var longest: u32 = 0;
    for (read.found.list()) |found| {
        if (found.kind != .declared or !std.mem.eql(u8, found.enum_name, enum_name)) continue;
        const field = story_paths.field_value(document, document.value(found.node), name);
        if (field == no_node) continue;
        const place: TextPlace = .{ .data_file = step.map.data_file, .node = field };
        if (checker.rules.translated.get(place)) |forms| {
            for (forms) |form| longest = @max(longest, length_of(form));
            continue;
        }
        const is_list = document.node(field).tag == .array;
        var node = if (is_list) document.node(field).first_child else field;
        const count = if (is_list) document.node(field).child_count else 1;
        for (0..count) |_| {
            var buffer: [limits.text_value_bytes_max]u8 = undefined;
            longest = @max(longest, length_of(text_at(document, node, &buffer) orelse ""));
            node = document.node(node).next_sibling;
        }
    }
    return longest;
}

/// The longest text that the table of `cell` has in its column.
fn longest_cell(checker: *const Checker, cell: Cell) u32 {
    const overlays = checker.rules.overlays;
    const overlay = if (cell.data_file < overlays.len) overlays[cell.data_file] else null;
    const read = if (overlay) |*own| own else checker.slots.read_of(cell.data_file);
    const document = &read.document;
    const name = read.schema.member_name(cell.member);
    const root = document.node(kreate_data.document.Document.root);
    assert(root.tag == .map);
    var longest: u32 = 0;
    var entry = root.first_child;
    for (0..root.child_count) |_| {
        const field = story_paths.field_value(document, document.value(entry), name);
        if (field != no_node) {
            var buffer: [limits.text_value_bytes_max]u8 = undefined;
            longest = @max(longest, length_of(text_at(document, field, &buffer) orelse ""));
        }
        entry = document.node(entry).next_sibling;
    }
    return longest;
}

/// The text at `node`, or null for a `null`.
pub fn text_at(
    document: *const kreate_data.document.Document,
    node: u32,
    buffer: *[limits.text_value_bytes_max]u8,
) ?[]const u8 {
    const found = document.node(node);
    if (found.tag == .null) return null;
    // The check found each string short enough.
    return kreate_data.values.decode_string(found.tag, document.text(node), buffer) catch
        unreachable;
}
