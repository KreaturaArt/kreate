//! The language packs of the story that plays (spec §10.5), made from its catalogs when a language
//! is first asked for: a story that nobody plays translated costs nothing.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const kreate = @import("kreate");
const reports = @import("reports.zig");

const alignment: std.mem.Alignment = .fromByteUnits(kreate.alignment_max);
/// What is wrong with the catalogs is reported so far: `kreate check` says it all.
const remarks_reported_max = 8;

const Asked = union(enum) { not_yet, missing, made: *const kreate.Pack };

/// It stays where it is, as its packs point at it.
pub const Translations = struct {
    /// The packs, and what they are made of.
    arena: std.heap.ArenaAllocator,
    files: []const kreate.File = &.{},
    linking: *const kreate.Linking = undefined,
    /// By the language's place among the story's.
    asked: []Asked = &.{},
    packs: ?kreate.Packs = null,
    remarks_count: u32 = 0,

    pub fn init(allocator: Allocator) Translations {
        return .{ .arena = .init(allocator) };
    }

    // lint: allow recursion: it calls the arena's.
    pub fn deinit(translations: *Translations) void {
        translations.arena.deinit();
        translations.* = undefined;
    }

    /// `files` are the story's, its catalogs among them; `linking` is their link.
    pub fn ready(
        translations: *Translations,
        files: []const kreate.File,
        linking: *const kreate.Linking,
    ) Allocator.Error!void {
        assert(translations.asked.len == 0);
        const count = linking.linked.?.languages.len;
        translations.files = files;
        translations.linking = linking;
        translations.asked = try translations.arena.allocator().alloc(Asked, count);
        @memset(translations.asked, .not_yet);
    }

    /// The pack of the story's language at `place`, or null, the reason reported.
    pub fn find(translations: *Translations, place: u32) ?*const kreate.Pack {
        assert(place > 0 and place < translations.asked.len);
        const asked = &translations.asked[place];
        if (asked.* == .not_yet) {
            const code = translations.linking.linked.?.languages[place].text();
            if (translations.make(code)) |pack| {
                asked.* = .{ .made = pack };
            } else |failure| {
                asked.* = .missing;
                reports.failed("the story can't be shown in '{s}': {t}", .{ code, failure });
            }
            translations.report_remarks();
        }
        return if (asked.* == .made) asked.made else null;
    }

    fn make(translations: *Translations, code: []const u8) !*const kreate.Pack {
        const arena = translations.arena.allocator();
        const linked = translations.linking.linked.?;
        if (translations.packs == null) {
            translations.packs = @as(kreate.Packs, undefined);
            const packs = &translations.packs.?;
            const gpa = translations.arena.child_allocator;
            const files = translations.files;
            packs.init(gpa, arena, files, translations.linking) catch |failure| {
                translations.report_remarks();
                translations.packs = null;
                return failure;
            };
        }
        const bytes = try translations.packs.?.pack_bytes(code);
        const size: usize = @intCast(try kreate.pack_memory_bytes(linked, bytes));
        const memory = try arena.alignedAlloc(u8, alignment, size);
        const pack = try arena.create(kreate.Pack);
        pack.* = try kreate.load_pack(linked, bytes, memory);
        return pack;
    }

    /// What the packs leave out, as their catalogs have it wrong.
    fn report_remarks(translations: *Translations) void {
        const packs = &(translations.packs orelse return);
        const remarks = packs.remarks.items;
        assert(translations.remarks_count <= remarks.len);
        for (remarks[translations.remarks_count..]) |*remark| {
            translations.remarks_count += 1;
            // The story shows an outdated one's source text, as one that isn't translated.
            if (remark.kind == .outdated or translations.remarks_count > remarks_reported_max) {
                continue;
            }
            var buffer: [reports.text_bytes_max]u8 = undefined;
            var writer: std.Io.Writer = .fixed(&buffer);
            remark.write(&writer) catch {};
            reports.warned("{s}", .{writer.buffered()});
        }
    }
};
