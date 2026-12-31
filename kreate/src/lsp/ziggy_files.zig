//! What is Ziggy's own in a Ziggy file (spec §11.5.6): the errors of its syntax and of a
//! document against its schema, and its layout, from Ziggy's module (build.zig.zon). Each call
//! allocates in what it is given, so a file that needs more than that only goes without.
//!
//! A check that fails within the module would end the server, so what is known to fail one in
//! v0.3.0 is found before the module sees it (`refusal_of`), and a document is checked against
//! its schema in schema_errors.zig. The fuzz test (ziggy_files_test.zig) looks for more.

const std = @import("std");
const assert = std.debug.assert;
const ziggy = @import("ziggy");
const Language = @import("documents.zig").Language;
const schema_errors = @import("schema_errors.zig");
const Span = @import("ranges.zig").Span;

const Allocator = std.mem.Allocator;
const Location = ziggy.Tokenizer.Token.Loc;
const SchemaLocation = ziggy.schema.Tokenizer.Token.Loc;
const SchemaTokenizer = ziggy.schema.Tokenizer;

/// Something that is wrong with a file.
pub const Finding = struct {
    span: Span,
    /// Else it is only worth knowing.
    is_error: bool = true,
    message: []const u8,
};

/// What is wrong with the document `text`, against the text `schema` if it has one. A schema
/// with an error of its own says nothing of its documents.
pub fn check_document(
    arena: Allocator,
    text: []const u8,
    schema: ?[]const u8,
) Allocator.Error![]const Finding {
    const source = try arena.dupeSentinel(u8, text, 0);
    if (refusal_of(.document, source)) |refusal| return arena.dupe(Finding, &.{refusal});
    space_line_ends(source);
    const ast: ziggy.Ast = try .init(arena, source, .{});
    var findings: std.ArrayList(Finding) = .empty;
    for (ast.errors) |found| {
        // Formatting mends the two.
        const is_error = switch (found.tag) {
            .wrong_field_style, .wrong_field_separator => false,
            else => true,
        };
        const span = span_of(source, found.main_location);
        try add(arena, &findings, span, found.tag, is_error);
    }
    if (findings.items.len > 0) return findings.items;
    const errors = try errors_against(arena, schema, ast, source);
    for (errors) |found| {
        try add(arena, &findings, span_of(source, found.main_location), found.tag, true);
    }
    return findings.items;
}

/// The errors of a document without one of its syntax against its schema, or, without one,
/// against what holds for every document.
fn errors_against(
    arena: Allocator,
    schema: ?[]const u8,
    document: ziggy.Ast,
    document_source: [:0]const u8,
) Allocator.Error![]const ziggy.schema.Ast.ValidationError {
    assert(document.errors.len == 0);
    const text = schema orelse
        return ziggy.schema.validateDefault(arena, document, document_source);
    const source = try arena.dupeSentinel(u8, text, 0);
    if (refusal_of(.schema, source) != null) return &.{};
    const ast: ziggy.schema.Ast = try .init(arena, source);
    if (ast.errors.len > 0) return &.{};
    const pair: schema_errors.Pair = .{
        .schema = &ast,
        .schema_source = source,
        .document = &document,
        .document_source = document_source,
    };
    return schema_errors.find(arena, &pair);
}

/// What is wrong with the schema `text`.
pub fn check_schema(arena: Allocator, text: []const u8) Allocator.Error![]const Finding {
    const source = try arena.dupeSentinel(u8, text, 0);
    if (refusal_of(.schema, source)) |refusal| return arena.dupe(Finding, &.{refusal});
    const ast: ziggy.schema.Ast = try .init(arena, source);
    var findings: std.ArrayList(Finding) = .empty;
    for (ast.errors) |found| {
        // The struct that it leads to has the error.
        const is_error = found.tag != .infinite_loop_field;
        const span = span_of(source, found.main_location);
        try add(arena, &findings, span, found.tag, is_error);
    }
    return findings.items;
}

/// The file as `ziggy fmt` writes it, but for the empty line that this adds to a document in
/// v0.3.0; null for one with a syntax error. Its lines end in `\n`.
pub fn format(arena: Allocator, language: Language, text: []const u8) Allocator.Error!?[]const u8 {
    if (refusal_of(language, try arena.dupeSentinel(u8, text, 0)) != null) return null;
    const lines = try std.mem.replaceOwned(u8, arena, text, "\r\n", "\n");
    const source = try arena.dupeSentinel(u8, lines, 0);
    var output: std.Io.Writer.Allocating = .init(arena);
    const writer = &output.writer;
    switch (language) {
        .document => {
            const ast: ziggy.Ast = try .init(arena, source, .{});
            if (ast.has_syntax_errors) return null;
            ast.render(source, .plain, writer) catch return error.OutOfMemory;
        },
        .schema => {
            const ast: ziggy.schema.Ast = try .init(arena, source);
            if (ast.has_syntax_errors) return null;
            writer.print("{f}", .{ast.fmt(source)}) catch return error.OutOfMemory;
        },
        .script => unreachable,
    }
    return output.written();
}

fn add(
    arena: Allocator,
    findings: *std.ArrayList(Finding),
    span: Span,
    tag: anytype,
    is_error: bool,
) Allocator.Error!void {
    const message = try std.fmt.allocPrint(arena, "{f}", .{tag});
    try findings.append(arena, .{ .span = span, .is_error = is_error, .message = message });
}

/// `location` is of a document or of a schema.
fn span_of(source: [:0]const u8, location: anytype) Span {
    comptime assert(@TypeOf(location) == Location or @TypeOf(location) == SchemaLocation);
    assert(location.start <= location.end);
    assert(location.end <= source.len);
    return .{ .start = location.start, .end = location.end };
}

/// Why Ziggy's module mustn't see a text, or null.
fn refusal_of(language: Language, source: [:0]const u8) ?Finding {
    assert(language != .script);
    if (std.mem.indexOfScalar(u8, source, 0)) |at| {
        return .{
            .span = .{ .start = @intCast(at), .end = @intCast(at + 1) },
            .message = "a zero byte",
        };
    }
    if (language == .schema) return unbound_comment_of(source);
    // The module doesn't know the byte, and fails a check when it follows a field's name.
    var start: usize = 0;
    while (std.mem.indexOfScalarPos(u8, source, start, '\r')) |at| {
        start = at + 1;
        // At a line's end it is taken out.
        if (source[start] == '\n') continue;
        return .{
            .span = .{ .start = @intCast(at), .end = @intCast(start) },
            .message = "a '\\r' that ends no line",
        };
    }
    return null;
}

/// The doc comment on nothing in a schema, if there is one. The module fails a check at the
/// next doc comment.
fn unbound_comment_of(source: [:0]const u8) ?Finding {
    var tokenizer: SchemaTokenizer = .init;
    var comment: ?SchemaLocation = null;
    // Each turn but the last takes a byte at least.
    for (0..source.len + 1) |_| {
        const token = tokenizer.next(source);
        switch (token.tag) {
            .doc_comment_line => comment = comment orelse token.loc,
            .identifier, .struct_kw, .union_kw, .root_sigil => comment = null,
            else => if (comment) |unbound| {
                return .{
                    .span = span_of(source, unbound),
                    .message = "a doc comment on nothing",
                };
            },
        }
        if (token.tag == .eof) return null;
    }
    unreachable;
}

/// Makes a space of each `\r`, all of which end lines, so that every byte keeps its place.
fn space_line_ends(source: [:0]u8) void {
    std.mem.replaceScalar(u8, source, '\r', ' ');
    assert(std.mem.indexOfScalar(u8, source, '\r') == null);
}
