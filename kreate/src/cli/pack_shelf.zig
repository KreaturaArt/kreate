//! The language packs that `kreate test` and `kreate play` switch to (spec §10.5, §11.2.3),
//! made in memory from the story's translations when a language is first asked for. A story whose
//! translations are broken so still runs in its source language, and one that nobody plays
//! translated costs nothing.

const std = @import("std");
const assert = std.debug.assert;
const kreate = @import("kreate");
const build_packs = @import("build_packs.zig");
const Context = @import("context.zig").Context;
const story_texts = @import("story_texts.zig");

const Pack = kreate.Pack;
const alignment = std.mem.Alignment.fromByteUnits(kreate.alignment_max);

/// It stays where it is, as what `source` gives points at it.
pub const Shelf = struct {
    context: *const Context,
    /// The story's folder, or its one script.
    path: []const u8,
    linking: *const kreate.Linking,
    /// The pack of each of the story's languages that was asked for, by its place among them.
    asked: []Asked,
    /// Ready once the first pack is asked for.
    packs: ?*kreate.Packs = null,
    /// How many of its remarks are written.
    remarks_count: u32 = 0,

    const Asked = union(enum) { not_yet, missing, made: *const Pack };

    pub fn init(
        context: *const Context,
        path: []const u8,
        linking: *const kreate.Linking,
    ) std.mem.Allocator.Error!Shelf {
        assert(path.len > 0);
        const languages = linking.linked.?.languages;
        const asked = try context.arena.alloc(Asked, languages.len);
        @memset(asked, .not_yet);
        return .{ .context = context, .path = path, .linking = linking, .asked = asked };
    }

    pub fn source(shelf: *Shelf) kreate.PackSource {
        return .{ .context = shelf, .find_pack = find_pack };
    }

    /// The pack of the language `code`, or null, the reason written.
    fn find_pack(context: *anyopaque, code: []const u8) ?*const Pack {
        const shelf: *Shelf = @ptrCast(@alignCast(context));
        for (shelf.linking.linked.?.languages, shelf.asked) |*language, *asked| {
            if (!std.mem.eql(u8, language.text(), code)) continue;
            if (asked.* == .not_yet) {
                const made = shelf.make(code);
                asked.* = if (made) |pack| .{ .made = pack } else |failure| missing: {
                    shelf.report(code, failure);
                    break :missing .missing;
                };
            }
            return if (asked.* == .made) asked.made else null;
        }
        return null;
    }

    fn make(shelf: *Shelf, code: []const u8) !*const Pack {
        const context = shelf.context;
        const arena = context.arena;
        const linked = shelf.linking.linked.?;
        const packs = shelf.packs orelse ready: {
            const codes = linked.languages[1..];
            const files = try build_packs.read_translations(context, shelf.path, codes);
            const packs = try arena.create(kreate.Packs);
            packs.init(context.gpa, arena, files, shelf.linking) catch |failure| {
                _ = build_packs.write_remarks(context, packs.remarks.items, false);
                return failure;
            };
            shelf.packs = packs;
            break :ready packs;
        };
        defer shelf.write_remarks(packs);
        const bytes = try packs.pack_bytes(code);
        const size: usize = @intCast(try kreate.pack_memory_bytes(linked, bytes));
        const memory = try arena.alignedAlloc(u8, alignment, size);
        const pack = try arena.create(Pack);
        pack.* = try kreate.load_pack(linked, bytes, memory);
        return pack;
    }

    /// Writes what is wrong with the catalogs read since the last time.
    fn write_remarks(shelf: *Shelf, packs: *const kreate.Packs) void {
        const remarks = packs.remarks.items;
        assert(shelf.remarks_count <= remarks.len);
        _ = build_packs.write_remarks(shelf.context, remarks[shelf.remarks_count..], false);
        shelf.remarks_count = @intCast(remarks.len);
    }

    fn report(shelf: *const Shelf, code: []const u8, failure: anyerror) void {
        switch (failure) {
            // Written already.
            error.Reported, error.CatalogInvalid => {},
            else => shelf.context.err.print("kreate: can't make the pack of '{s}': {t}\n", .{
                code, failure,
            }) catch {},
        }
    }
};
