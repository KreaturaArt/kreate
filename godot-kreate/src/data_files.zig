//! Data files that the game replaces while it plays (spec §3.6.9, §12.4): a mod's cards in the
//! place of the story's, and their translations.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const godot = @import("godot");
const compiler = @import("compiler");
const kreate = @import("kreate");
const reports = @import("reports.zig");
const saving = @import("saving.zig");
const variants = @import("variants.zig");
const KreateDirector = @import("director.zig").KreateDirector;

const Array = godot.builtin.Array;
const Block = []align(kreate.alignment_max) u8;
const PackedByteArray = godot.builtin.PackedByteArray;
const String = godot.builtin.String;

const path_of = compiler.replaced_texts.path_of;

const alignment: std.mem.Alignment = .fromByteUnits(kreate.alignment_max);

/// A data file's replacement, whose memory the story reads until the next one or its own again.
const Replacement = struct {
    document: Block = &.{},
    /// What holds the packs of its translations.
    packs: ?std.heap.ArenaAllocator = null,

    // lint: allow recursion: it calls the packs'.
    fn deinit(replacement: *Replacement, allocator: Allocator) void {
        allocator.free(replacement.document);
        if (replacement.packs) |packs| packs.deinit();
        replacement.* = .{};
    }
};

pub const DataFiles = struct {
    /// By the data file's record.
    replacements: []Replacement = &.{},

    pub fn init(allocator: Allocator, linked: *const kreate.Linked) Allocator.Error!DataFiles {
        const list = try allocator.alloc(Replacement, linked.documents.reads.len);
        @memset(list, .{});
        return .{ .replacements = list };
    }

    /// Hands the replacements that the story of `linked` has taken over from that of `before` to
    /// the data files they stand for now. The others go.
    // lint: allow recursion: it calls each replacement's.
    pub fn hand_over(
        files: *DataFiles,
        allocator: Allocator,
        before: *const kreate.Linked,
        linked: *const kreate.Linked,
        dropped: []const []const u8,
    ) Allocator.Error!void {
        const next: DataFiles = try .init(allocator, linked);
        for (files.replacements, 0..) |*replacement, index| {
            if (replacement.document.len == 0) continue;
            const path = path_of(before, @intCast(index));
            for (dropped) |lost| {
                if (std.mem.eql(u8, lost, path)) break;
            } else for (next.replacements, 0..) |*own, place| {
                if (!std.mem.eql(u8, path_of(linked, @intCast(place)), path)) continue;
                own.* = replacement.*;
                replacement.* = .{};
            }
        }
        files.deinit(allocator);
        files.* = next;
    }

    // lint: allow recursion: it calls each replacement's.
    pub fn deinit(files: *DataFiles, allocator: Allocator) void {
        for (files.replacements) |*replacement| replacement.deinit(allocator);
        allocator.free(files.replacements);
        files.* = .{};
    }

    /// The replacement of the data file at `path`, which the story has taken a call about.
    fn at(files: *DataFiles, story: *const kreate.Story, path: []const u8) *Replacement {
        var names = std.mem.splitScalar(u8, path, '.');
        const target = kreate.reads.find_first(&story.linked.tree, &names).?;
        assert(target.kind == .data_file);
        return &files.replacements[target.index];
    }
};

/// Puts the document `text` in the place of the data file at `path`, `cards` or `map.events`. A
/// document that breaks its schema or the story is refused, with an error that says where.
// lint: allow recursion: it calls the story's.
pub fn set_data(director: *KreateDirector, path: String, text: String) bool {
    const story = director.story_between_steps("set_data") orelse return false;
    var buffer: [variants.text_bytes_max]u8 = undefined;
    const name = variants.bytes_of(path, &buffer) orelse "";
    var bytes = text.toUtf8Buffer();
    defer bytes.deinit();
    const document = variants.slice_of(&bytes);
    const size: usize = @intCast(kreate.Story.data_memory_bytes(document.len));
    const memory = director.allocator.alignedAlloc(u8, alignment, size) catch
        @panic("out of memory");
    var diagnostic: kreate.Diagnostic = .{};
    var lost: [saving.dropped_max]kreate.Story.Lost = undefined;
    const replaced = story.set_data(name, document, memory, &diagnostic, &lost) catch |failure| {
        director.allocator.free(memory);
        if (failure == error.DataInvalid) {
            reports.failed("set_data: {s}:{d}:{d}: {s}", .{
                name, diagnostic.line, diagnostic.column, diagnostic.message(),
            });
        } else reports.failed("set_data: {s}: {t}", .{ name, failure });
        return false;
    };
    const replacement = director.data_files.at(story, name);
    replacement.deinit(director.allocator);
    replacement.document = memory;
    take_up(director, "set_data", &replaced);
    return true;
}

/// Gives the texts of the replaced data file at `path` their translations: `packs`, the bytes of
/// the files that `kreate build --mod` wrote, one of each language.
// lint: allow recursion: it calls the story's.
pub fn translate_data(director: *KreateDirector, path: String, packs: Array) bool {
    const story = director.story_between_steps("translate_data") orelse return false;
    var buffer: [variants.text_bytes_max]u8 = undefined;
    const name = variants.bytes_of(path, &buffer) orelse "";
    var arena: std.heap.ArenaAllocator = .init(director.allocator);
    const loaded = load_packs(arena.allocator(), packs) orelse {
        arena.deinit();
        return false;
    };
    story.translate_data(name, loaded) catch |failure| {
        arena.deinit();
        reports.failed("translate_data: {s}: {t}", .{ name, failure });
        return false;
    };
    const replacement = director.data_files.at(story, name);
    if (replacement.packs) |before| before.deinit();
    replacement.packs = arena;
    director.refresh_menu();
    director.go_on();
    return true;
}

fn load_packs(arena: Allocator, packs: Array) ?[]const *const kreate.DataPack {
    const count: usize = @intCast(packs.size());
    const loaded = arena.alloc(*const kreate.DataPack, count) catch @panic("out of memory");
    for (loaded, 0..) |*pack, index| {
        const value = packs.get(@intCast(index));
        defer value.deinit();
        var bytes = value.as(PackedByteArray) orelse {
            reports.failed("translate_data: each pack is a PackedByteArray", .{});
            return null;
        };
        defer bytes.deinit();
        const own = arena.create(kreate.DataPack) catch @panic("out of memory");
        own.* = load_pack(arena, variants.slice_of(&bytes)) catch |failure| {
            reports.failed("translate_data: pack {d}: {t}", .{ index, failure });
            return null;
        };
        pack.* = own;
    }
    return loaded;
}

// lint: allow recursion: it calls kreate's.
fn load_pack(arena: Allocator, bytes: []const u8) kreate.DataPackFault!kreate.DataPack {
    const size: usize = @intCast(try kreate.data_pack_memory_bytes(bytes));
    const memory = arena.alignedAlloc(u8, alignment, size) catch @panic("out of memory");
    return kreate.load_data_pack(bytes, memory);
}

/// Goes back to the story's own document of the data file at `path`.
// lint: allow recursion: it calls the story's.
pub fn clear_data(director: *KreateDirector, path: String) bool {
    const story = director.story_between_steps("clear_data") orelse return false;
    var buffer: [variants.text_bytes_max]u8 = undefined;
    const name = variants.bytes_of(path, &buffer) orelse "";
    var lost: [saving.dropped_max]kreate.Story.Lost = undefined;
    const replaced = story.clear_data(name, &lost) catch |failure| {
        reports.failed("clear_data: {s}: {t}", .{ name, failure });
        return false;
    };
    director.data_files.at(story, name).deinit(director.allocator);
    take_up(director, "clear_data", &replaced);
    return true;
}

/// Says what the change dropped, and goes on with what it left.
fn take_up(
    director: *KreateDirector,
    call: []const u8,
    replaced: *const kreate.Story.Replaced,
) void {
    const story = &director.playing.?.story;
    director.forget_dropped();
    for (replaced.lost) |lost| {
        var buffer: [variants.text_bytes_max]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        // A path fits: it is a key of a save too.
        story.write_lost(lost, &writer) catch unreachable;
        director.note_dropped("{t} {s}", .{ lost, writer.buffered() });
    }
    director.report_dropped(call, replaced.lost_count);
    director.refresh_menu();
    director.go_on();
}
