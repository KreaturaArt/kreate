//! `kreate build [DIR] --mod MOD` (spec §10.2.8, §11.4.1): checks the mod's data files as a
//! host's `set_data` does, and makes a data pack (docs/data_pack_format.md) for each language
//! that the mod has a catalog of. What a catalog has that breaks a rule is told at its line, and
//! the pack does without it; `--strict` refuses it, as it does for the story (build_packs.zig).

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const kreate = @import("kreate");
const Context = @import("context.zig").Context;
const build_packs = @import("build_packs.zig");
const mod_texts = @import("mod_texts.zig");
const story_texts = @import("story_texts.zig");

const catalog_import = compiler.catalog_import;
const data_pack = compiler.data_pack;
const Remark = kreate.PackRemark;

pub const Pack = struct {
    /// `de`.
    code: []const u8,
    bytes: []const u8,
};

/// The packs of the mod at `mod_path` of the story at `path`. That there are none is said.
pub fn make(
    context: *const Context,
    path: []const u8,
    mod_path: []const u8,
    strict: bool,
) story_texts.Error![]const Pack {
    const mod = try mod_texts.link(context, path, mod_path);
    defer mod.close(context);
    assert(mod.files.len > 0);
    if (mod.units.list.len == 0) {
        context.out.writeAll("the mod changes no text, so it needs no pack\n") catch {};
        return &.{};
    }
    const texts = try mod_texts.texts_of(context, &mod, mod_path);
    const arena = context.arena;
    var packs: std.ArrayList(Pack) = .empty;
    var remarks: std.ArrayList(Remark) = .empty;
    const codes = mod.linking.linked.?.languages;
    for (codes[1..]) |*code| {
        const translations = try read_language(context, &texts, code.text(), &remarks) orelse
            continue;
        const parts = try compiler.story_mod.pack(arena, mod.files, &mod.units, code, translations);
        const bytes = try arena.alloc(u8, @intCast(data_pack.image_bytes(&parts)));
        var writer: std.Io.Writer = .fixed(bytes);
        // The image is exactly `image_bytes` long.
        data_pack.write(&parts, &writer) catch unreachable;
        assert(writer.end == bytes.len);
        try packs.append(arena, .{ .code = code.text(), .bytes = bytes });
    }
    const refused = build_packs.write_remarks(context, remarks.items, strict);
    if (strict and refused > 0) return error.Reported;
    if (packs.items.len == 0) {
        context.out.print("the mod has no catalog yet: 'kreate export CODE --mod {s}' gives a " ++
            "language's\n", .{mod_path}) catch {};
    }
    return packs.items;
}

/// The mod's translations to `code`, or null without a catalog; what is wrong with them goes
/// to `remarks`.
fn read_language(
    context: *const Context,
    texts: *const story_texts.Texts,
    code: []const u8,
    remarks: *std.ArrayList(Remark),
) story_texts.Error!?[]const ?catalog_import.Translation {
    const arena = context.arena;
    const target = try texts.target(context, code);
    const entries = try texts.read_catalog(context, &target);
    if (entries.len == 0) return null;
    const all = texts.catalog_texts();
    const story: catalog_import.Story = .{
        .files = texts.files,
        .texts = &all,
        .lock = &texts.lock,
        .target = &target,
    };
    const returned: catalog_import.Returned = .{ .entries = entries };
    const reading =
        try catalog_import.read(context.gpa, arena, &story, &returned, .{ .is_own = true });
    const path = try target.path(arena);
    const kind: Remark.Kind = if (reading.is_other) .broken else .refused;
    try add_remarks(arena, remarks, kind, path, reading.faults);
    try add_remarks(arena, remarks, .outdated, path, reading.outdated);
    if (reading.is_other) {
        _ = build_packs.write_remarks(context, remarks.items, false);
        return error.Reported;
    }
    return reading.translations;
}

fn add_remarks(
    arena: std.mem.Allocator,
    remarks: *std.ArrayList(Remark),
    kind: Remark.Kind,
    path: []const u8,
    own: []const catalog_import.Remark,
) std.mem.Allocator.Error!void {
    assert(path.len > 0);
    for (own) |*remark| try remarks.append(arena, .{
        .kind = kind,
        .path = path,
        .line = remark.line,
        .context = remark.context,
        .message = remark.message,
    });
}
