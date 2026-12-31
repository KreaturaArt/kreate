//! A language's data (spec §10.1.7): the files `l10n/CODE/PATH.ziggy`, each laid over the
//! story's data file at `PATH.ziggy` (data_tree.zig). A field or an entry that an overlay
//! leaves out is the story's, or the one of the language it falls back on, so a language can
//! be translated bit by bit. What the two make is checked as a document that replaces the data
//! file is (story_replacement.zig): against its schema, and against the story.
//!
//! Only the tools run this: it allocates from an arena its caller frees.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const kreate_data = @import("kreate_data");
const data_edit = @import("data_edit.zig");
const data_tree = @import("data_tree.zig");
const memory_carver = @import("memory_carver.zig");
const story_data = @import("story_data.zig");
const story_files = @import("story_files.zig");
const story_linked = @import("story_linked.zig");
const story_replacement = @import("story_replacement.zig");

const Diagnostic = kreate_data.Diagnostic;
const Entry = story_files.Entry;
const Linked = story_linked.Linked;
const Schema = kreate_data.schema.Schema;
const Tree = data_tree.Tree;
const Writing = data_tree.Writing;
const alignment = std.mem.Alignment.fromByteUnits(memory_carver.alignment_max);

/// A data file as a language has it.
pub const Overlay = struct {
    data_file: u32,
    /// The whole document: what the language's file has, over what it leaves out.
    bytes: []const u8,
    tree: Tree,
    /// The language's own file, or null when it has none and this is the one of the language it
    /// falls back on.
    own: ?Own = null,

    pub const Own = struct { bytes: []const u8, tree: Tree };

    fn less(_: void, left: Overlay, right: Overlay) bool {
        return left.data_file < right.data_file;
    }
};

pub const Error = Allocator.Error || error{
    /// A file breaks a rule: a diagnostic says which.
    OverlayInvalid,
};

/// Whether a field of the data file of `schema` is text that the catalogs translate, so no
/// overlay may stand over the file (spec §13.2.8).
pub fn has_texts(schema: *const Schema) bool {
    assert(schema.types.len > 0);
    for (schema.members) |*member| if (is_text(member.marker.kind)) return true;
    return is_text(schema.root_marker.kind);
}

fn is_text(kind: kreate_data.schema.MarkerKind) bool {
    return switch (kind) {
        .text, .plural, .template => true,
        .none, .area, .character, .@"enum", .item, .range => false,
    };
}

pub const Language = struct {
    linked: *const Linked,
    /// `de`.
    code: []const u8,
    /// Files among which the language's are, each at its path in the story.
    entries: []const Entry,
    /// Those of the language it falls back on, sorted.
    under: []const Overlay,
};

/// The data files that `language` has, or the one it falls back on, sorted by data file. Each
/// file that breaks a rule adds to `faults`.
pub fn read(
    gpa: Allocator,
    arena: Allocator,
    language: *const Language,
    faults: *std.ArrayList(Diagnostic),
) Error![]const Overlay {
    assert(language.code.len > 0);
    const faults_before = faults.items.len;
    var overlays: std.ArrayList(Overlay) = .empty;
    var files: u32 = 0;
    for (language.entries) |*entry| {
        const path = story_files.overlaid_by(entry.path, language.code) orelse continue;
        files += 1;
        var reader: Reader = .{
            .gpa = gpa,
            .arena = arena,
            .language = language,
            .entry = entry,
        };
        const overlay = reader.read_file(path) catch |failure| switch (failure) {
            error.OutOfMemory => return error.OutOfMemory,
            error.OverlayInvalid => {
                try faults.append(arena, reader.diagnostic);
                continue;
            },
        };
        try overlays.append(arena, overlay);
    }
    const files_max = core.limits.data_overlays_per_language_max;
    if (files > files_max) {
        var fault: Diagnostic = .{};
        const path = try std.fmt.allocPrint(arena, "l10n/{s}", .{language.code});
        fault.set(path, "", 0, "a language has at most {d} data files", .{files_max});
        try faults.append(arena, fault);
    }
    if (faults.items.len > faults_before) return error.OverlayInvalid;
    for (language.under) |*below| {
        const is_own = for (overlays.items) |*own| {
            if (own.data_file == below.data_file) break true;
        } else false;
        if (is_own) continue;
        var inherited = below.*;
        inherited.own = null;
        try overlays.append(arena, inherited);
    }
    std.mem.sort(Overlay, overlays.items, {}, Overlay.less);
    return overlays.items;
}

/// The documents of `overlays`, each at its data file's place among the story's; null for a
/// file that the language has as the source.
pub fn read_documents(
    arena: Allocator,
    linked: *const Linked,
    overlays: []const Overlay,
) Allocator.Error![]const ?story_data.Read {
    const reads = try arena.alloc(?story_data.Read, linked.documents.reads.len);
    @memset(reads, null);
    for (overlays) |*overlay| {
        const size: usize = @intCast(story_replacement.memory_bytes(overlay.bytes.len));
        const memory = try arena.alignedAlloc(u8, alignment, size);
        var diagnostic: Diagnostic = .{};
        const data_file = overlay.data_file;
        assert(reads[data_file] == null);
        // It was checked when it was laid over the story's.
        reads[data_file] =
            story_replacement.read(linked, data_file, overlay.bytes, memory, &diagnostic) catch
                unreachable;
    }
    return reads;
}

const Reader = struct {
    gpa: Allocator,
    arena: Allocator,
    language: *const Language,
    entry: *const Entry,
    diagnostic: Diagnostic = .{},

    fn fail(
        reader: *Reader,
        offset: u32,
        comptime format: []const u8,
        arguments: anytype,
    ) error{OverlayInvalid} {
        const entry = reader.entry;
        reader.diagnostic.set(entry.path, entry.bytes, offset, format, arguments);
        return error.OverlayInvalid;
    }

    /// The overlay of the data file at `path`.
    fn read_file(reader: *Reader, path: []const u8) Error!Overlay {
        const linked = reader.language.linked;
        const data_file: u32 = for (linked.tree.data_files, 0..) |file, index| {
            if (std.mem.eql(u8, linked.files[file.document].path, path)) break @intCast(index);
        } else return reader.fail(0, "the story has no data file '{s}' for it to stand over", .{
            path,
        });
        const shipped = &linked.documents.reads[data_file].?;
        if (has_texts(&shipped.schema)) {
            return reader.fail(0, "'{s}' is the catalog's to translate: keep grammar " ++
                "apart", .{path});
        }
        var tree = try base_of(reader.arena, reader.language, data_file);
        const layer = 1 + tree_layers(&tree);
        const own = try reader.parse(tree.nodes.items[Tree.root].kind, layer);
        try tree.lay_over(&own);
        const writing: Writing = try .of(&tree);
        try reader.check(data_file, &tree, &writing, layer);
        return .{
            .data_file = data_file,
            .bytes = writing.text.items,
            .tree = tree,
            .own = .{ .bytes = reader.entry.bytes, .tree = own },
        };
    }

    /// The file's own document, over one whose value is of the kind `kind`. One with nothing
    /// but comments leaves everything out.
    fn parse(reader: *Reader, kind: data_tree.Kind, layer: u32) Error!Tree {
        assert(layer > 0);
        const entry = reader.entry;
        const has_names = kind == .@"struct" or kind == .map;
        if (has_names and data_edit.has_only_comments(entry.bytes)) {
            return .empty(reader.arena, kind, layer);
        }
        const nodes_max = @min(entry.bytes.len, core.limits.data_file_bytes_max) + 1;
        const nodes = try reader.gpa.alloc(kreate_data.document.Node, nodes_max);
        defer reader.gpa.free(nodes);
        const document = kreate_data.document.parse(
            entry.bytes,
            nodes,
            entry.path,
            &reader.diagnostic,
        ) catch |failure| switch (failure) {
            error.DocumentInvalid => return error.OverlayInvalid,
            // Each node takes a byte at least.
            error.NodeBufferFull => unreachable,
        };
        return .of(reader.arena, &document, layer);
    }

    /// Checks what `writing` has of `tree` as the document of `data_file`. A fault is told
    /// where the file has the value, or at its start for one that it leaves out.
    fn check(
        reader: *Reader,
        data_file: u32,
        tree: *const Tree,
        writing: *const Writing,
        layer: u32,
    ) Error!void {
        const found = &reader.diagnostic;
        const linked = reader.language.linked;
        if (try is_valid(reader.gpa, linked, data_file, writing, found)) return;
        const node = &tree.nodes.items[writing.node_at(found.line)];
        const offset = if (node.layer == layer) node.start else 0;
        const message = try reader.arena.dupe(u8, found.message());
        return reader.fail(offset, "{s}", .{message});
    }
};

/// What stands under the file that `language` has over `data_file`: the story's document, or
/// what the language it falls back on makes of it.
pub fn base_of(arena: Allocator, language: *const Language, data_file: u32) Allocator.Error!Tree {
    for (language.under) |*below| {
        if (below.data_file != data_file) continue;
        var tree: Tree = .{ .arena = arena, .nodes = try below.tree.nodes.clone(arena) };
        tree.uncover();
        return tree;
    }
    return .of(arena, &language.linked.documents.reads[data_file].?.document, 0);
}

/// Whether what `writing` has may be the document of `data_file`; if not, `diagnostic` says
/// why, at its line there.
fn is_valid(
    gpa: Allocator,
    linked: *const Linked,
    data_file: u32,
    writing: *const Writing,
    diagnostic: *Diagnostic,
) Allocator.Error!bool {
    const bytes = writing.text.items;
    assert(bytes.len > 0);
    const size: usize = @intCast(story_replacement.memory_bytes(bytes.len));
    const memory = try gpa.alignedAlloc(u8, alignment, size);
    defer gpa.free(memory);
    _ = story_replacement.read(linked, data_file, bytes, memory, diagnostic) catch return false;
    return true;
}

/// Why a tree can't be a language's file.
pub const Fault = struct {
    /// The unit whose value breaks the rule, or `data_tree.none` for one that was in the file.
    unit: u32,
    message: []const u8,
};

/// Checks `own` as the file that `language` has over `data_file`, as `read` does one.
pub fn check(
    gpa: Allocator,
    arena: Allocator,
    language: *const Language,
    data_file: u32,
    own: *const Tree,
) Allocator.Error!?Fault {
    var tree = try base_of(arena, language, data_file);
    try tree.lay_over(own);
    const writing: Writing = try .of(&tree);
    var diagnostic: Diagnostic = .{};
    if (try is_valid(gpa, language.linked, data_file, &writing, &diagnostic)) return null;
    assert(diagnostic.message().len > 0);
    return .{
        .unit = tree.nodes.items[writing.node_at(diagnostic.line)].unit,
        .message = try arena.dupe(u8, diagnostic.message()),
    };
}

/// How many documents were laid over the first of `tree`.
fn tree_layers(tree: *const Tree) u32 {
    var layers: u32 = 0;
    for (tree.nodes.items) |*node| layers = @max(layers, node.layer);
    return layers;
}
