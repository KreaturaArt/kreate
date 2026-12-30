//! A language pack's parts (pack_image.zig), taken from the story linked with its lines
//! translated (translated_story.zig). That story's messages are the story's, by their indices,
//! but its strings, paths and code are its own: `Assembler` finds the story's string and path
//! for each that a translated line names, and adds those that the story lacks after its own.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const language_overlays = @import("language_overlays.zig");
const linked_image = @import("linked_image.zig");
const pack_image = @import("pack_image.zig");
const story_linked = @import("story_linked.zig");
const unit_instructions = @import("unit_instructions.zig");
const unit_module = @import("unit.zig");
const unit_tables = @import("unit_tables.zig");

const Code = core.languages.Code;
const CodeRange = unit_tables.CodeRange;
const ImagePath = linked_image.ImagePath;
const Linked = story_linked.Linked;
const MessagePiece = unit_tables.MessagePiece;
const Opcode = unit_instructions.Opcode;
const Overlay = language_overlays.Overlay;
const Parts = pack_image.Parts;
const Path = story_linked.Path;
const StringId = unit_module.StringId;
const Target = core.code.Target;

pub const none = pack_image.none;

/// The translation of a data field.
pub const DataText = struct {
    data_file: u32,
    node: u32,
    language: u32,
    forms: []const []const u8,

    fn less(_: void, left: DataText, right: DataText) bool {
        if (left.data_file != right.data_file) return left.data_file < right.data_file;
        return left.node < right.node;
    }
};

pub const ItemName = struct {
    declaration: u32,
    language: u32,
    name: []const u8,

    fn less(_: void, left: ItemName, right: ItemName) bool {
        return left.declaration < right.declaration;
    }
};

/// What a pack is made of.
pub const Texts = struct {
    source: *const Linked,
    /// The same story with its lines translated.
    translated: *const Linked,
    /// The pack's language, then those its other texts are in.
    languages: []const Code,
    /// For each message, the place among `languages` of its translation's, or `none`.
    line_languages: []const u32,
    data: []DataText,
    items: []ItemName,
    /// Sorted by data file.
    overlays: []const Overlay,
};

/// The parts of the pack of `texts`, which are sorted. All of it is of `arena`.
pub fn assemble(arena: Allocator, texts: *const Texts) Allocator.Error!Parts {
    const source = texts.source;
    assert(texts.languages.len > 0);
    assert(texts.line_languages.len == source.tables.messages.len);
    assert(texts.translated.tables.messages.len == source.tables.messages.len);
    var assembler: Assembler = .{
        .arena = arena,
        .source = source,
        .translated = texts.translated,
    };
    try assembler.index_paths();
    const lines = try arena.alloc(pack_image.Line, texts.line_languages.len);
    for (lines, texts.line_languages, 0..) |*line, language, message| {
        line.* = .of_source;
        if (language == none) continue;
        assert(language < texts.languages.len);
        line.* = .{ .language = language, .pieces = try assembler.add_line(@intCast(message)) };
    }
    const data_texts = try assembler.add_data(texts.data);
    const item_names = try assembler.add_items(texts.items);
    var overlay_bytes: std.ArrayList(u8) = .empty;
    const overlays = try arena.alloc(pack_image.Overlay, texts.overlays.len);
    for (overlays, texts.overlays) |*record, *overlay| {
        assert(overlay.bytes.len > 0);
        record.* = .{ .data_file = overlay.data_file, .bytes = .{
            .start = @intCast(overlay_bytes.items.len),
            .count = @intCast(overlay.bytes.len),
        } };
        try overlay_bytes.appendSlice(arena, overlay.bytes);
    }
    const story = try arena.alloc(u64, 1);
    story[0] = linked_image.hash_of(source);
    return .{
        .story = story,
        .languages = texts.languages,
        .lines = lines,
        .pieces = assembler.pieces.items,
        .string_bytes = assembler.string_bytes.items,
        .string_ends = assembler.string_ends.items,
        .code_opcodes = assembler.code_opcodes.items,
        .code_operands = assembler.code_operands.items,
        .paths = assembler.paths.items,
        .path_steps = assembler.path_steps.items,
        .data_texts = data_texts,
        .data_forms = assembler.data_forms.items,
        .item_names = item_names,
        .overlays = overlays,
        .overlay_bytes = overlay_bytes.items,
    };
}

const Assembler = struct {
    arena: Allocator,
    source: *const Linked,
    translated: *const Linked,
    pieces: std.ArrayList(MessagePiece) = .empty,
    string_bytes: std.ArrayList(u8) = .empty,
    string_ends: std.ArrayList(u32) = .empty,
    code_opcodes: std.ArrayList(u8) = .empty,
    code_operands: std.ArrayList(u32) = .empty,
    paths: std.ArrayList(ImagePath) = .empty,
    path_steps: std.ArrayList(StringId) = .empty,
    data_forms: std.ArrayList(StringId) = .empty,
    /// The pack's own strings, by their bytes.
    strings: std.StringHashMapUnmanaged(StringId) = .empty,
    /// The story's paths, then the pack's, by what they are.
    path_places: std.StringHashMapUnmanaged(u32) = .empty,

    fn index_paths(assembler: *Assembler) Allocator.Error!void {
        for (assembler.source.paths, 0..) |*path, index| {
            const key = try assembler.key_of(assembler.source, path);
            const entry = try assembler.path_places.getOrPut(assembler.arena, key);
            if (!entry.found_existing) entry.value_ptr.* = @intCast(index);
        }
        assert(assembler.path_places.count() <= assembler.source.paths.len);
    }

    /// The story's string of `text`, or the pack's.
    fn string_of(assembler: *Assembler, text: []const u8) Allocator.Error!StringId {
        if (assembler.source.tree.find_string(text)) |own| return own;
        assert(text.len > 0);
        const entry = try assembler.strings.getOrPut(assembler.arena, text);
        if (entry.found_existing) return entry.value_ptr.*;
        const place = assembler.source.strings.count() + assembler.string_ends.items.len;
        entry.value_ptr.* = @fromBackingInt(@intCast(place));
        try assembler.string_bytes.appendSlice(assembler.arena, text);
        const end: u32 = @intCast(assembler.string_bytes.items.len);
        try assembler.string_ends.append(assembler.arena, end);
        return entry.value_ptr.*;
    }

    /// The pieces of the translated line `message`, added.
    fn add_line(assembler: *Assembler, message: u32) Allocator.Error!unit_tables.Range {
        const range = assembler.translated.tables.messages[message].pieces;
        const pieces = assembler.translated.tables.message_pieces[range.start..][0..range.count];
        const start: u32 = @intCast(assembler.pieces.items.len);
        for (pieces, 0..) |piece, index| {
            var added = piece;
            added.text = try assembler.string_of(assembler.translated.strings.get(piece.text));
            if (!piece.code.is_empty()) added.code = try assembler.add_code(piece.code);
            if (piece.site != none) {
                added.site = assembler.site_of(message, pieces[0..index], piece);
            }
            try assembler.pieces.append(assembler.arena, added);
        }
        if (pieces.len == 0) return .empty;
        return .{ .start = start, .count = @intCast(pieces.len) };
    }

    /// The site in the story of the variation `piece`, which `before` come before in its line:
    /// of the line's variations of its kind and its choices, the one at the same place. A
    /// translation has the variations its line has (translated_text.zig), maybe elsewhere.
    fn site_of(
        assembler: *const Assembler,
        message: u32,
        before: []const MessagePiece,
        piece: MessagePiece,
    ) u32 {
        const own_sites = assembler.translated.tables.variation_sites;
        const site = own_sites[piece.site];
        var place: u32 = 0;
        for (before) |other| {
            if (other.site == none) continue;
            place += @intFromBool(is_alike(site, own_sites[other.site]));
        }
        const tables = &assembler.source.tables;
        const range = tables.messages[message].pieces;
        for (tables.message_pieces[range.start..][0..range.count]) |other| {
            if (other.site == none) continue;
            if (!is_alike(site, tables.variation_sites[other.site])) continue;
            if (place == 0) return other.site;
            place -= 1;
        }
        unreachable;
    }

    /// The code `range` of a translated line, added.
    fn add_code(assembler: *Assembler, range: CodeRange) Allocator.Error!CodeRange {
        const tables = &assembler.translated.tables;
        const place = assembler.source.tables.code_opcodes.len + assembler.code_opcodes.items.len;
        const start: u32 = @intCast(place);
        const opcodes = tables.code_opcodes[range.start..][0..range.count];
        const operands = tables.code_operands[range.start..][0..range.count];
        for (opcodes, operands) |byte, operand| {
            const opcode: Opcode = @fromBackingInt(@intCast(byte));
            const added = switch (unit_instructions.operand_kind(opcode)) {
                .none, .integer, .decimal, .count, .builtin => operand,
                .string => string: {
                    const own: StringId = @fromBackingInt(operand);
                    const text = assembler.translated.strings.get(own);
                    break :string (try assembler.string_of(text)).to_int();
                },
                .reference => try assembler.target_of(operand),
                // Inside the range, or at its end.
                .target => operand - range.start + start,
                // A line's code prints no other, and holds no rows.
                .message, .ask, .site => unreachable,
            };
            try assembler.code_opcodes.append(assembler.arena, byte);
            try assembler.code_operands.append(assembler.arena, added);
        }
        assert(range.count > 0);
        return .{ .start = start, .count = range.count };
    }

    /// The two stories have the same declarations and records: only paths differ.
    fn target_of(assembler: *Assembler, operand: u32) Allocator.Error!u32 {
        const target: Target = @bitCast(operand);
        if (target.kind != .path) return operand;
        const translated = assembler.translated;
        const path = &translated.paths[target.index];
        const key = try assembler.key_of(translated, path);
        const entry = try assembler.path_places.getOrPut(assembler.arena, key);
        if (!entry.found_existing) {
            const source = assembler.source;
            entry.value_ptr.* = @intCast(source.paths.len + assembler.paths.items.len);
            const steps_start = source.path_steps.len + assembler.path_steps.items.len;
            var record: ImagePath = .of(path, translated.documents.bytes);
            record.steps.start = @intCast(steps_start);
            for (translated.path_steps[path.steps.start..][0..path.steps.count]) |step| {
                const own = try assembler.string_of(translated.strings.get(step));
                try assembler.path_steps.append(assembler.arena, own);
            }
            try assembler.paths.append(assembler.arena, record);
        }
        return @bitCast(Target.of(.path, entry.value_ptr.*));
    }

    /// What tells `path` from others: its start and its end, and the names it steps by. Both
    /// stories have the same data.
    fn key_of(
        assembler: *const Assembler,
        linked: *const Linked,
        path: *const Path,
    ) Allocator.Error![]const u8 {
        var record: ImagePath = .of(path, linked.documents.bytes);
        record.steps.start = 0;
        var key: std.ArrayList(u8) = .empty;
        try key.appendSlice(assembler.arena, std.mem.asBytes(&record));
        for (linked.path_steps[path.steps.start..][0..path.steps.count]) |step| {
            try key.appendSlice(assembler.arena, linked.strings.get(step));
            try key.append(assembler.arena, 0);
        }
        assert(key.items.len >= @sizeOf(ImagePath));
        return key.items;
    }

    fn add_data(
        assembler: *Assembler,
        texts: []DataText,
    ) Allocator.Error![]const pack_image.DataText {
        std.mem.sort(DataText, texts, {}, DataText.less);
        const records = try assembler.arena.alloc(pack_image.DataText, texts.len);
        for (records, texts) |*record, *text| {
            assert(text.forms.len > 0);
            const start: u32 = @intCast(assembler.data_forms.items.len);
            for (text.forms) |form| {
                try assembler.data_forms.append(assembler.arena, try assembler.string_of(form));
            }
            record.* = .{
                .data_file = text.data_file,
                .node = text.node,
                .language = text.language,
                .forms = .{ .start = start, .count = @intCast(text.forms.len) },
            };
        }
        return records;
    }

    fn add_items(
        assembler: *Assembler,
        items: []ItemName,
    ) Allocator.Error![]const pack_image.ItemName {
        std.mem.sort(ItemName, items, {}, ItemName.less);
        const records = try assembler.arena.alloc(pack_image.ItemName, items.len);
        for (records, items) |*record, *item| {
            assert(item.name.len > 0);
            record.* = .{
                .declaration = item.declaration,
                .language = item.language,
                .name = try assembler.string_of(item.name),
            };
        }
        return records;
    }
};

fn is_alike(left: unit_tables.VariationSite, right: unit_tables.VariationSite) bool {
    return left.builtin == right.builtin and left.choices == right.choices;
}
