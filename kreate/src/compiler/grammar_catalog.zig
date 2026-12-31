//! A language's data between its catalog and its files (spec §10.1.7). What the game reads is
//! the file `l10n/CODE/PATH.ziggy`; the catalog `l10n/CODE.po` keeps from which values of the
//! story's each translation was made. So the file's value is the translation, whoever wrote
//! it, and a value that the catalog doesn't have, or has otherwise, counts as made from the
//! story as it is (`own_entries`). `files_of` puts what an import brought into the files.
//!
//! Only the tools run this: it allocates from an arena its caller frees.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const catalog_comments = @import("catalog_comments.zig");
const data_edit = @import("data_edit.zig");
const data_tree = @import("data_tree.zig");
const grammar_units = @import("grammar_units.zig");
const grammar_values = @import("grammar_values.zig");
const language_overlays = @import("language_overlays.zig");
const po = @import("po.zig");

const Overlay = language_overlays.Overlay;
const Step = grammar_units.Step;
const Tree = data_tree.Tree;
const Unit = grammar_units.Unit;
const Units = grammar_units.Units;
const limits = core.limits;

/// The data of one language.
pub const Data = struct {
    language: language_overlays.Language,
    /// Its own files and those of the language it falls back on.
    overlays: []const Overlay,
};

/// The language's own file over `data_file`, or null without one.
fn own_of(overlays: []const Overlay, data_file: u32) ?*const Overlay.Own {
    for (overlays) |*overlay| {
        if (overlay.data_file == data_file) return if (overlay.own) |*own| own else null;
    }
    return null;
}

/// `entries`, a language's catalog, with the values of its files in the place of what it has
/// of them.
///
/// An array is whole, so a file has elements that aren't translated: the story's, as they were
/// when the first of them was. They have no entry, nor has an element that the catalog lacks
/// but whose array it knows.
pub fn own_entries(
    arena: Allocator,
    grammar: *const Units,
    entries: []const po.Entry,
    overlays: []const Overlay,
) Allocator.Error![]const po.Entry {
    if (grammar.list.len == 0) return entries;
    const values = try values_of(arena, grammar, overlays);
    var places: std.StringHashMapUnmanaged(u32) = .empty;
    for (grammar.list, 0..) |*unit, place| {
        try places.put(arena, unit.context, @intCast(place));
    }
    const is_seen = try arena.alloc(bool, grammar.list.len);
    @memset(is_seen, false);
    var known: std.AutoHashMapUnmanaged(Array, void) = .empty;
    var list: std.ArrayList(po.Entry) = .empty;
    for (entries) |*entry| {
        const place = places.get(entry.source.context orelse "") orelse {
            try list.append(arena, entry.*);
            continue;
        };
        const unit = &grammar.list[place];
        const value = values[place];
        const is_same = if (value) |text| std.mem.eql(u8, text, entry.forms[0]) else false;
        // The reader tells a second entry of a context.
        if (is_same or is_seen[place]) {
            try list.append(arena, entry.*);
            if (array_of(unit)) |array| try known.put(arena, array, {});
        } else if (value) |text| {
            if (array_of(unit) == null or !std.mem.eql(u8, text, unit.text)) {
                try list.append(arena, try entry_of(arena, grammar, unit, text, entry));
            }
        }
        is_seen[place] = true;
    }
    for (values, is_seen, grammar.list) |value, seen, *unit| {
        const text = value orelse continue;
        if (seen) continue;
        if (array_of(unit)) |array| {
            if (known.contains(array) or std.mem.eql(u8, text, unit.text)) continue;
        }
        try list.append(arena, try entry_of(arena, grammar, unit, text, null));
    }
    return list.items;
}

/// What the files of `overlays` have of each unit of `grammar`, as a catalog has it, or null.
fn values_of(
    arena: Allocator,
    grammar: *const Units,
    overlays: []const Overlay,
) Allocator.Error![]const ?[]const u8 {
    const values = try arena.alloc(?[]const u8, grammar.list.len);
    for (values, grammar.list) |*value, *unit| {
        value.* = null;
        const own = own_of(overlays, unit.data_file) orelse continue;
        const ziggy = data_edit.value_at(&own.tree, unit.step) orelse continue;
        value.* = try grammar_values.text_of_written(arena, ziggy, unit.form);
    }
    return values;
}

/// The entry of `text`, a value of `unit` that only the language's file has.
fn entry_of(
    arena: Allocator,
    grammar: *const Units,
    unit: *const Unit,
    text: []const u8,
    before: ?*const po.Entry,
) Allocator.Error!po.Entry {
    assert(text.len > 0);
    const fingerprint = grammar.fingerprint_of(unit);
    return .{
        .comments = if (before) |entry| entry.comments else &.{},
        .extracted = try arena.dupe([]const u8, &.{
            try catalog_comments.fingerprint_text(arena, fingerprint),
        }),
        .source = .{ .context = unit.context, .text = unit.text },
        .forms = try arena.dupe([]const u8, &.{text}),
        .line = if (before) |entry| entry.line else 1,
    };
}

const Array = struct {
    data_file: u32,
    /// The way to it, null for the document itself.
    step: ?*const Step,
};

/// The outermost array that the value of `unit` stands in, or null.
fn array_of(unit: *const Unit) ?Array {
    var array: ?Array = null;
    var maybe_step = unit.step;
    for (0..limits.data_nesting_max + 1) |_| {
        const step = maybe_step orelse return array;
        if (step.kind == .element) array = .{ .data_file = unit.data_file, .step = step.parent };
        maybe_step = step.parent;
    }
    unreachable;
}

/// Checks `values`, what the catalogs have of each unit of `grammar`, or null, in the files of
/// `data`: `faults` gets why each can't stand there.
pub fn check(
    gpa: Allocator,
    arena: Allocator,
    data: *const Data,
    grammar: *const Units,
    values: []?[]const u8,
    faults: []?[]const u8,
) Allocator.Error!void {
    assert(values.len == grammar.list.len and faults.len == values.len);
    @memset(faults, null);
    for (grammar.list, values, faults) |*unit, *value, *fault| {
        const text = value.* orelse continue;
        switch (try grammar_values.written_of(arena, text, unit.form)) {
            .ziggy => {},
            .fault => |message| {
                fault.* = message;
                value.* = null;
            },
        }
    }
    var start: u32 = 0;
    while (start < grammar.list.len) {
        const end = end_of_file(grammar, start);
        try check_file(gpa, arena, data, grammar, start, values[0..end], faults[0..end]);
        start = end;
    }
}

/// Where the units of the data file that the one at `start` is of end.
fn end_of_file(grammar: *const Units, start: u32) u32 {
    const list = grammar.list;
    var end = start + 1;
    while (end < list.len and list[end].data_file == list[start].data_file) end += 1;
    assert(end > start);
    return end;
}

/// How many values of a file are told to break its schema: each takes a check of the file.
const file_faults_max = 100;

/// Checks the values from `start` on, all of one data file.
fn check_file(
    gpa: Allocator,
    arena: Allocator,
    data: *const Data,
    grammar: *const Units,
    start: u32,
    values: []?[]const u8,
    faults: []?[]const u8,
) Allocator.Error!void {
    assert(start < values.len);
    const data_file = grammar.list[start].data_file;
    for (0..file_faults_max) |_| {
        const edited = try edit_of(arena, data, grammar, start, values) orelse return;
        const found = try language_overlays.check(
            gpa,
            arena,
            &data.language,
            data_file,
            &edited.tree,
        ) orelse return;
        // The file was good before, so what breaks a rule is a value put there.
        if (found.unit == data_tree.none) return refuse_all(start, values, faults, found.message);
        assert(found.unit >= start and values[found.unit] != null);
        values[found.unit] = null;
        faults[found.unit] = found.message;
    }
    const message = std.fmt.comptimePrint(
        "not checked: {d} other values of its file break a rule",
        .{file_faults_max},
    );
    refuse_all(start, values, faults, message);
}

fn refuse_all(
    start: u32,
    values: []?[]const u8,
    faults: []?[]const u8,
    message: []const u8,
) void {
    assert(message.len > 0);
    for (values[start..], faults[start..]) |*value, *fault| {
        if (value.* == null) continue;
        value.* = null;
        fault.* = message;
    }
}

const Edited = struct {
    tree: Tree,
    own: ?*const Overlay.Own,
};

/// The language's file with `values` from `start` on, all of one data file, or null when it
/// has them.
fn edit_of(
    arena: Allocator,
    data: *const Data,
    grammar: *const Units,
    start: u32,
    values: []const ?[]const u8,
) Allocator.Error!?Edited {
    const data_file = grammar.list[start].data_file;
    const linked = data.language.linked;
    const source: Tree = try .of(arena, &linked.documents.reads[data_file].?.document, 0);
    const own = own_of(data.overlays, data_file);
    var tree: Tree = if (own) |found|
        .{ .arena = arena, .nodes = try found.tree.nodes.clone(arena) }
    else empty: {
        const kind = source.nodes.items[Tree.root].kind;
        break :empty try .empty(arena, if (kind == .leaf) .map else kind, 0);
    };
    const base = try language_overlays.base_of(arena, &data.language, data_file);
    var edit: data_edit.Edit = .{ .tree = &tree, .source = &source, .base = &base };
    var sets: u32 = 0;
    for (grammar.list[start..values.len], values[start..], start..) |*unit, value, place| {
        const text = value orelse continue;
        if (data_edit.value_at(&tree, unit.step)) |ziggy| {
            const before = try grammar_values.text_of_written(arena, ziggy, unit.form);
            if (std.mem.eql(u8, before, text)) continue;
        }
        const written = try grammar_values.written_of(arena, text, unit.form);
        try edit.set(unit.step, written.ziggy, @intCast(place));
        sets += 1;
    }
    if (sets == 0) return null;
    _ = try edit.arrange();
    return .{ .tree = tree, .own = own };
}

/// The data files of the language with `values`, what an import has of each unit of `grammar`
/// or null, all of them checked.
pub fn overlays_with(
    arena: Allocator,
    data: *const Data,
    grammar: *const Units,
    values: []const ?[]const u8,
) Allocator.Error![]const Overlay {
    assert(values.len == grammar.list.len);
    var overlays: std.ArrayList(Overlay) = .empty;
    try overlays.appendSlice(arena, data.overlays);
    var start: u32 = 0;
    while (start < grammar.list.len) {
        const end = end_of_file(grammar, start);
        defer start = end;
        const edited = try edit_of(arena, data, grammar, start, values[0..end]) orelse continue;
        const data_file = grammar.list[start].data_file;
        var tree = try language_overlays.base_of(arena, &data.language, data_file);
        try tree.lay_over(&edited.tree);
        const writing: data_tree.Writing = try .of(&tree);
        const overlay: Overlay = .{
            .data_file = data_file,
            .bytes = writing.text.items,
            .tree = tree,
        };
        for (overlays.items) |*own| {
            if (own.data_file != data_file) continue;
            own.* = overlay;
            break;
        } else try overlays.append(arena, overlay);
    }
    return overlays.items;
}

/// A language's data file as an import leaves it.
pub const File = struct {
    /// `l10n/de/table/nouns.ziggy`.
    path: []const u8,
    bytes: []const u8,
    /// Whether it had comments after its first value, which aren't kept.
    has_lost_comments: bool,
};

/// The files that change with `entries`, a whole catalog that an import merged.
pub fn files_of(
    arena: Allocator,
    data: *const Data,
    grammar: *const Units,
    entries: []const po.Entry,
) Allocator.Error![]const File {
    var texts: std.StringHashMapUnmanaged([]const u8) = .empty;
    for (entries) |*entry| {
        const context = entry.source.context orelse continue;
        if (grammar_units.is_context(context)) try texts.put(arena, context, entry.forms[0]);
    }
    const values = try arena.alloc(?[]const u8, grammar.list.len);
    for (values, grammar.list) |*value, *unit| value.* = texts.get(unit.context);
    var files: std.ArrayList(File) = .empty;
    var start: u32 = 0;
    while (start < grammar.list.len) {
        const end = end_of_file(grammar, start);
        defer start = end;
        const edited = try edit_of(arena, data, grammar, start, values[0..end]) orelse continue;
        const linked = data.language.linked;
        const document = linked.tree.data_files[grammar.list[start].data_file].document;
        const before = if (edited.own) |own| own.bytes else "";
        var text: std.Io.Writer.Allocating = .init(arena);
        data_edit.write(&edited.tree, data_edit.heading_of(before), &text.writer) catch
            return error.OutOfMemory;
        try files.append(arena, .{
            .path = try std.fmt.allocPrint(arena, "l10n/{s}/{s}", .{
                data.language.code, linked.files[document].path,
            }),
            .bytes = text.written(),
            .has_lost_comments = data_edit.has_inner_comments(before),
        });
    }
    return files.items;
}
