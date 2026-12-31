//! `kreate export CODE [DIR] [--mod MOD] [--format po|csv|xliff] [-o FILE]` (spec §10.3,
//! §11.4.1): a language's catalog for the translation office, which is the story as it is with the
//! translations of `l10n/CODE.po` (catalog.zig) and of the language's data files
//! (grammar_catalog.zig). A line that is new is empty, and one whose text changed is fuzzy, with
//! the text it was translated from. It goes to standard output without `-o`.
//!
//! It changes no file of the story: what comes back, `kreate import` takes. With `--mod`, the
//! texts are those that the mod's data files changed (mod_texts.zig).

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const Context = @import("context.zig").Context;
const mod_texts = @import("mod_texts.zig");
const story_texts = @import("story_texts.zig");
const Status = @import("root.zig").Status;

const catalog = compiler.catalog;

const usage = "usage: kreate export CODE [DIR] [--mod MOD] [--format po|csv|xliff] [-o FILE]\n";

const Format = enum { po, csv, xliff };

const Options = struct {
    code: []const u8,
    path: []const u8 = ".",
    mod: ?[]const u8 = null,
    output: ?[]const u8 = null,
    format: Format = .po,
};

/// The command's name is a keyword of Zig.
pub fn run_export(context: *const Context, arguments: []const []const u8) Status {
    const options = read_options(arguments) orelse {
        context.err.writeAll(usage) catch {};
        return .usage;
    };
    write_catalog(context, &options) catch |failure| {
        if (failure == error.OutOfMemory) {
            context.err.writeAll("kreate: no memory for the story's catalog\n") catch {};
        }
        return .failed;
    };
    return .ok;
}

fn read_options(arguments: []const []const u8) ?Options {
    var positions: [2]?[]const u8 = @splat(null);
    var output: ?[]const u8 = null;
    var mod: ?[]const u8 = null;
    var format: Format = .po;
    var index: u32 = 0;
    while (index < arguments.len) : (index += 1) {
        const argument = arguments[index];
        const has_value = index + 1 < arguments.len;
        if (std.mem.eql(u8, argument, "-o") and has_value and output == null) {
            index += 1;
            output = arguments[index];
        } else if (std.mem.eql(u8, argument, "--mod") and has_value and mod == null) {
            index += 1;
            mod = arguments[index];
        } else if (std.mem.eql(u8, argument, "--format") and has_value) {
            index += 1;
            format = std.meta.stringToEnum(Format, arguments[index]) orelse return null;
        } else if (argument.len == 0 or argument[0] == '-') {
            return null;
        } else {
            const position = if (positions[0] == null) &positions[0] else &positions[1];
            if (position.* != null) return null;
            position.* = argument;
        }
    }
    const code = positions[0] orelse return null;
    assert(code.len > 0);
    return .{
        .code = code,
        .path = positions[1] orelse ".",
        .mod = mod,
        .output = output,
        .format = format,
    };
}

fn write_catalog(context: *const Context, options: *const Options) story_texts.Error!void {
    const arena = context.arena;
    const texts = try mod_texts.open_texts(context, options.path, options.mod);
    defer texts.close(context);
    const target = try texts.target(context, options.code);
    const all = texts.catalog_texts();
    const before = try compiler.grammar_catalog.own_entries(
        arena,
        &all.grammar,
        try texts.read_catalog(context, &target),
        (try texts.read_data(context, &target)).overlays,
    );
    const merged = try catalog.merge(arena, &all, &target, before);
    var bytes: std.Io.Writer.Allocating = .init(arena);
    const entries = merged.entries;
    const source_code = all.source_code();
    const writer = &bytes.writer;
    const written = switch (options.format) {
        .po => compiler.po.write(entries, writer),
        .csv => compiler.catalog_csv.write(arena, entries, source_code, &target, writer),
        .xliff => compiler.catalog_xliff.write(arena, entries, source_code, &target, writer),
    };
    written catch return error.OutOfMemory;
    const output = options.output orelse {
        context.out.writeAll(bytes.written()) catch {
            return story_texts.report(context, "can't write to the standard output", .{});
        };
        return;
    };
    try story_texts.write_file(context, context.cwd, output, bytes.written());
    const counts = merged.counts;
    context.out.print("wrote {s}: {d} text{s}, {d} not translated, {d} fuzzy\n", .{
        output,
        counts.texts,
        if (counts.texts == 1) "" else "s",
        counts.empty,
        counts.fuzzy,
    }) catch {};
}
