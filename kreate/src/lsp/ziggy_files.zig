//! What is Ziggy's own in a Ziggy file (spec §11.5.6): the errors of its syntax and of a
//! document against its schema, and its layout, from Ziggy's module (build.zig.zon). Each call
//! allocates in what it is given, so a file that needs more than that only goes without.
//!
//! A check that fails within the module would end the server: the fuzz test
//! (ziggy_files_test.zig) looks for one.

const std = @import("std");
const assert = std.debug.assert;
const ziggy = @import("ziggy");
const Language = @import("documents.zig").Language;
const Span = @import("ranges.zig").Span;

const Allocator = std.mem.Allocator;
const Location = ziggy.Tokenizer.Token.Loc;
const SchemaLocation = ziggy.schema.Tokenizer.Token.Loc;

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
    if (zero_byte_of(text) != null) return &.{};
    const source = try arena.dupeSentinel(u8, text, 0);
    const ast: ziggy.schema.Ast = try .init(arena, source);
    if (ast.errors.len > 0) return &.{};
    return ast.validate(arena, source, document, document_source);
}

/// What is wrong with the schema `text`.
pub fn check_schema(arena: Allocator, text: []const u8) Allocator.Error![]const Finding {
    if (zero_byte_of(text)) |found| return arena.dupe(Finding, &.{found});
    const source = try arena.dupeSentinel(u8, text, 0);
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

/// The file as `ziggy fmt` writes it, or null for one with a syntax error. Its lines end in
/// `\n`.
pub fn format(arena: Allocator, language: Language, text: []const u8) Allocator.Error!?[]const u8 {
    const source = try arena.dupeSentinel(u8, text, 0);
    var output: std.Io.Writer.Allocating = .init(arena);
    const writer = &output.writer;
    switch (language) {
        .document => {
            const ast: ziggy.Ast = try .init(arena, source, .{});
            if (ast.has_syntax_errors) return null;
            ast.render(source, .plain, writer) catch return error.OutOfMemory;
        },
        .schema => {
            if (zero_byte_of(text) != null) return null;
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

/// The first zero byte of a schema, where Ziggy's module takes it to end: it would find nothing
/// wrong behind it, and leave that out of the layout. In a document the module finds it itself.
fn zero_byte_of(schema: []const u8) ?Finding {
    const at = std.mem.indexOfScalar(u8, schema, 0) orelse return null;
    assert(at < schema.len);
    return .{
        .span = .{ .start = @intCast(at), .end = @intCast(at + 1) },
        .message = "invalid control byte",
    };
}
