//! What may stand in a marker of kreate's (spec §3.6.3) while it is written: after
//! `/// kreate: `, on the first line of a doc comment, the kinds that fit the field, the union
//! or the root below it, and after a kind the names that it takes. The schema's tokens say
//! what stands below, so a schema that doesn't parse yet has them too.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const core = @import("core");
const kreate_data = @import("kreate_data");
const candidates_module = @import("candidates.zig");
const completions = @import("completions.zig");
const ranges = @import("ranges.zig");

const Allocator = std.mem.Allocator;
const Candidate = candidates_module.Candidate;
const Candidates = candidates_module.Candidates;
const DeclarationKind = kreate_data.schema.DeclarationKind;
const MarkerKind = kreate_data.schema.MarkerKind;
const Offer = completions.Offer;
const Place = completions.Place;
const Span = ranges.Span;
const Tokenizer = kreate_data.schema_tokenizer.Tokenizer;
const TypeTag = kreate_data.schema.TypeTag;

const none = kreate_data.schema.none;

/// What may stand at `place` of a schema.
pub fn find(place: *const Place) Allocator.Error!?Offer {
    const marker = marker_at(place.text, place.offset) orelse return null;
    const subject = try read_subject(place.arena, place.text, place.offset) orelse return null;
    var list: std.ArrayList(Candidate) = .empty;
    if (marker.kind) |word| {
        const kind = std.meta.stringToEnum(MarkerKind, word) orelse return null;
        if (!fits(kind, &subject)) return null;
        switch (kind) {
            .@"enum", .item => {
                // A union is its own enum.
                if (subject.role == .@"union") return null;
                const story = place.story orelse return null;
                // As the type of a parameter, only an enum may stand there, not its items.
                var enums: Candidates = .{ .story = story, .names = .parameter_type };
                try enums.add_items("", null);
                list = enums.list;
            },
            .template => for (subject.slots) |name| {
                const detail = "struct";
                const slots: Candidate =
                    .{ .label = name, .kind = .Struct, .detail = detail, .rank = .inside };
                try list.append(place.arena, slots);
            },
            .none, .text, .plural, .area, .character, .range => return null,
        }
    } else for (std.enums.values(MarkerKind)) |kind| {
        if (!fits(kind, &subject)) continue;
        if ((kind == .template or kind == .range) and !has_document(place)) continue;
        try list.append(place.arena, .{
            .label = @tagName(kind),
            .kind = .Keyword,
            .detail = words_of(kind),
            .rank = .inside,
        });
    }
    return .{ .word = marker.word, .typed = marker.typed, .candidates = list.items };
}

/// Whether values are read by the schema, as a text template is one.
fn has_document(place: *const Place) bool {
    const story = place.story orelse return true;
    const files = story.files();
    const file = compiler.story_data.find_file(files, place.path) orelse return true;
    return !compiler.story_data.is_enum_schema(files, files[file]);
}

fn words_of(kind: MarkerKind) []const u8 {
    return switch (kind) {
        .none => unreachable,
        .text => "text to translate",
        .plural => "plural forms to translate",
        .area => "an area's path",
        .character => "a character's path",
        .@"enum" => "items the story knows",
        .item => "an enum's item",
        .template => "text with slots",
        .range => "the first and the last whole number",
    };
}

/// A marker that is being written.
const Written = struct {
    /// The kind or the name at the cursor.
    word: Span,
    /// The part of it before the cursor.
    typed: []const u8,
    /// The kind before it, where the cursor is after that.
    kind: ?[]const u8,
};

fn marker_at(text: []const u8, offset: u32) ?Written {
    assert(offset <= text.len);
    const before = std.mem.findScalarLast(u8, text[0..offset], '\n');
    const line_start = if (before) |at| at + 1 else 0;
    const line = std.mem.trimStart(u8, text[line_start..offset], " \t");
    const prefix = "/// kreate: ";
    if (!std.mem.startsWith(u8, line, prefix)) return null;
    if (before) |end| {
        const above_start = if (std.mem.findScalarLast(u8, text[0..end], '\n')) |at| at + 1 else 0;
        const above = std.mem.trimStart(u8, text[above_start..end], " \t");
        // Only a doc comment's first line is a marker.
        if (std.mem.startsWith(u8, above, "///")) return null;
    }
    const written = line[prefix.len..];
    const space = std.mem.findScalar(u8, written, ' ');
    const typed = if (space) |at| written[at + 1 ..] else written;
    for (typed) |byte| if (!ranges.is_word_byte(byte)) return null;
    var word: Span = .{ .start = @intCast(offset - typed.len), .end = offset };
    while (word.end < text.len and ranges.is_word_byte(text[word.end])) word.end += 1;
    return .{ .word = word, .typed = typed, .kind = if (space) |at| written[0..at] else null };
}

/// What stands below a marker, as far as its kinds go.
const Subject = struct {
    role: enum { root, field, @"union", case },
    type: Type = .{},
    /// The structs that a template's slots may be declared by.
    slots: []const []const u8 = &.{},
};

const Type = struct {
    /// Null for one that isn't one of Ziggy's, or not written yet.
    tag: ?TypeTag = null,
    /// Of a list's or a map's.
    element: ?TypeTag = null,
    is_element_optional: bool = false,
};

/// As `schema_markers.check` has it.
fn fits(kind: MarkerKind, subject: *const Subject) bool {
    if (subject.role == .@"union") return kind == .@"enum";
    if (subject.role == .case and kind != .range) return false;
    const tag = subject.type.tag orelse return false;
    if (subject.role == .root and tag != .map) return false;
    const element = subject.type.element;
    return switch (kind) {
        .none => false,
        .text, .template => tag == .bytes,
        .area, .character => tag == .bytes or tag == .map,
        .plural => tag == .slice and element == .bytes and !subject.type.is_element_optional,
        .@"enum" => tag == .map,
        .item => tag == .any or (tag == .slice and element == .any),
        .range => tag == .int,
    };
}

const Declared = struct { name: []const u8, kind: DeclarationKind, parent: u32 };

/// Reads the schema `text`, of which what is written after the doc comment at `offset` is the
/// subject. Null if it takes no marker.
fn read_subject(arena: Allocator, text: []const u8, offset: u32) Allocator.Error!?Subject {
    var tokenizer: Tokenizer = .init(text);
    var declared: std.ArrayList(Declared) = .empty;
    var open: core.BoundedStack(u32, core.limits.parser_nesting_max) = .{};
    var around = open;
    var subject: ?Subject = null;
    var is_below = false;
    var root_name: []const u8 = "";
    // Every token takes a byte at least.
    for (0..text.len + 1) |_| {
        const token = tokenizer.next();
        if (token.tag == .end_of_file) break;
        if (token.start > offset and token.tag != .doc_comment and !is_below) {
            is_below = true;
            around = open;
            const top = open.top();
            const holder = if (top) |index| declared.items[index.*].kind else null;
            subject = subject_at(tokenizer, token.tag, holder);
        }
        switch (token.tag) {
            .root => root_name = last_name(tokenizer, text),
            .keyword_struct, .keyword_union => {
                var ahead = tokenizer;
                const name = ahead.next();
                const parent = if (open.top()) |index| index.* else none;
                try declared.append(arena, .{
                    .name = if (name.tag == .identifier) text[name.start..name.end] else "",
                    .kind = if (token.tag == .keyword_struct) .@"struct" else .@"union",
                    .parent = parent,
                });
            },
            .brace_left => {
                if (declared.items.len == 0) return null;
                open.push(@intCast(declared.items.len - 1)) catch return null;
            },
            .brace_right => _ = open.pop(),
            else => {},
        }
    }
    var found = subject orelse return null;
    if (found.role == .field) {
        const holders = around.items[0..around.count];
        found.slots = try slots_of(arena, declared.items, holders, root_name);
    }
    return found;
}

/// What starts with a token of tag `first`, in a declaration of kind `holder`, or in none.
/// `after` goes on behind it.
fn subject_at(
    after: Tokenizer,
    first: kreate_data.schema_tokenizer.Tag,
    holder: ?DeclarationKind,
) ?Subject {
    var tokenizer = after;
    switch (first) {
        .root => {
            if (tokenizer.next().tag != .equal) return null;
            return .{ .role = .root, .type = read_type(&tokenizer) };
        },
        .keyword_union => return .{ .role = .@"union" },
        .identifier => {
            const kind = holder orelse return null;
            if (tokenizer.next().tag != .colon) return null;
            return .{
                .role = switch (kind) {
                    .@"struct" => .field,
                    .@"union" => .case,
                },
                .type = read_type(&tokenizer),
            };
        },
        else => return null,
    }
}

fn read_type(tokenizer: *Tokenizer) Type {
    const outer, _ = read_step(tokenizer);
    if (outer != .slice and outer != .map) return .{ .tag = outer };
    const element, const is_optional = read_step(tokenizer);
    return .{ .tag = outer, .element = element, .is_element_optional = is_optional };
}

/// The next sigil or name of a type, and whether it is optional.
fn read_step(tokenizer: *Tokenizer) struct { ?TypeTag, bool } {
    var token = tokenizer.next();
    const is_optional = token.tag == .question;
    if (is_optional) token = tokenizer.next();
    const tag: ?TypeTag = switch (token.tag) {
        .slice => .slice,
        .map => .map,
        .keyword_bytes => .bytes,
        .keyword_int => .int,
        .keyword_float => .float,
        .keyword_bool => .bool,
        .keyword_any => .any,
        .identifier => .named,
        else => null,
    };
    return .{ tag, is_optional };
}

/// The name at the end of the root's type, after its `$`, or nothing.
fn last_name(after: Tokenizer, text: []const u8) []const u8 {
    var tokenizer = after;
    for (0..core.limits.data_nesting_max) |_| {
        const token = tokenizer.next();
        switch (token.tag) {
            .equal, .question, .slice, .map => {},
            .identifier => return text[token.start..token.end],
            else => return "",
        }
    }
    return "";
}

/// The structs declared in what is around the field, its `holders`, or in the root struct
/// (§3.6.11).
fn slots_of(
    arena: Allocator,
    declared: []const Declared,
    holders: []const u32,
    root_name: []const u8,
) Allocator.Error![]const []const u8 {
    var names: std.ArrayList([]const u8) = .empty;
    for (declared) |declaration| {
        const parent = declaration.parent;
        if (declaration.kind != .@"struct" or parent == none or declaration.name.len == 0) {
            continue;
        }
        const is_around = std.mem.findScalar(u32, holders, parent) != null;
        const outer = declared[parent];
        const is_root = outer.parent == none and std.mem.eql(u8, outer.name, root_name);
        if (is_around or is_root) try names.append(arena, declaration.name);
    }
    return names.items;
}

test "a marker offers what fits below it" {
    // `¦` is the cursor. Then the word there, and what may stand there.
    const root = "$ = {:}Card\nstruct Card {\n";
    const cases = [_]struct { []const u8, []const u8 }{
        .{ "/// kreate: ¦\n$ = {:}Card", "area character enum" },
        .{ "/// kreate: ¦\n$ = Card", "" },
        .{ root ++ "/// kreate: ¦\n a: bytes }", "text area character template" },
        .{ root ++ "/// kreate: te¦xt\n/// Docs.\n a: ?bytes }", "text area character template" },
        .{ root ++ "/// kreate: ¦\n a: {:}int }", "area character enum" },
        .{ root ++ "/// kreate: ¦\n a: []bytes }", "plural" },
        .{ root ++ "/// kreate: ¦\n a: []?bytes }", "" },
        .{ root ++ "/// kreate: ¦\n a: any }", "item" },
        .{ root ++ "/// kreate: ¦\n a: []any }", "item" },
        .{ root ++ "/// kreate: ¦\n a: int }", "range" },
        .{ root ++ "/// kreate: range ¦\n a: int }", "-" },
        .{ root ++ "/// kreate: ¦\n a: }", "" },
        .{ root ++ "/// kreate: ¦\n union A { b } }", "enum" },
        .{ root ++ "/// kreate: ¦\n struct A { b: int } }", "-" },
        .{ root ++ "union A {\n/// kreate: ¦\n b, c } }", "-" },
        .{ root ++ "union A {\n/// kreate: ¦\n b: int, c } }", "range" },
        .{ root ++ "union A {\n/// kreate: ¦\n b: bytes, c } }", "" },
        .{ root ++ "/// Docs.\n/// kreate: ¦\n a: any }", "-" },
        .{ root ++ "/// kreate: ¦", "-" },
        .{ root ++ "/// kreate: template ¦\n a: bytes, struct T { b: int } union U { x } }", "T" },
        .{ root ++ "/// kreate: template T ¦\n a: bytes, struct T { b: int } }", "-" },
        .{ root ++ "/// kreate: template ¦\n a: int, struct T { b: int } }", "-" },
        .{ root ++ "/// kreate: text ¦\n a: bytes }", "-" },
        .{
            root ++ "struct A {\n/// kreate: template ¦\n a: bytes, struct T { b: int } }" ++
                " struct B { struct C { d: int } } }",
            "A T B",
        },
    };
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for (cases) |case| {
        const marked, const expected = case;
        errdefer std.debug.print("at {s}\n", .{marked});
        const offset = std.mem.find(u8, marked, "¦").?;
        const after = marked[offset + "¦".len ..];
        const text = try std.mem.concat(arena, u8, &.{ marked[0..offset], after });
        const offer = try find(&.{
            .arena = arena,
            .story = null,
            .path = "cards.ziggy-schema",
            .text = text,
            .offset = @intCast(offset),
            .takes_markdown = true,
        }) orelse {
            try std.testing.expectEqualStrings(expected, "-");
            continue;
        };
        var labels: std.Io.Writer.Allocating = .init(arena);
        for (offer.candidates, 0..) |candidate, position| {
            if (position > 0) try labels.writer.writeByte(' ');
            try labels.writer.writeAll(candidate.label);
        }
        try std.testing.expectEqualStrings(expected, labels.written());
    }
}
