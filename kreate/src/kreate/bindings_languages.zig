//! The languages of a Zig core's story (spec §10.5, §11.3.3): `Language`, an enum of the
//! codes in the manifest, the source language first, and the bytes of each language's pack.
//! A release build has them from its bindings, where `kreate.addStory` embeds them; a dev
//! build that links its story itself gives those it made of the same files.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const bindings = @import("bindings.zig");
const languages = @import("languages.zig");

const Linked = compiler.story_linked.Linked;
const Names = bindings.Names;
const pack_image = compiler.pack_image;

/// The bytes of a pack for each of the enum `Language`. The source language needs none, and
/// null for another one says that the story can't switch to it.
pub fn Packs(comptime Language: type) type {
    return std.EnumArray(Language, ?[]const u8);
}

/// The packs that the bindings embed.
pub fn embedded(comptime names: Names) Packs(names.language) {
    var packs: Packs(names.language) = .initFill(null);
    inline for (comptime std.enums.values(names.language)) |language| {
        const code = @tagName(language);
        if (@hasDecl(names.packs, code)) packs.set(language, @field(names.packs, code));
    }
    assert(packs.values[0] == null);
    return packs;
}

/// The memory that any of `packs` loads into for the story `linked`. One that isn't a pack of
/// it takes none: setting its language says why.
pub fn load_bytes_max(linked: *const Linked, packs: []const ?[]const u8) u64 {
    var bytes_max: u64 = 0;
    for (packs) |maybe_bytes| {
        const bytes = maybe_bytes orelse continue;
        bytes_max = @max(bytes_max, pack_image.load_memory_bytes(linked, bytes) catch 0);
    }
    return bytes_max;
}

/// Whether the languages of `linked` are `codes`, in the same order.
pub fn check(linked: *const Linked, codes: []const [:0]const u8) error{BindingsDiffer}!void {
    assert(codes.len > 0);
    if (!std.mem.eql(u8, languages.source_code(linked), codes[0])) return error.BindingsDiffer;
    if (@max(1, linked.languages.len) != codes.len) return error.BindingsDiffer;
    for (linked.languages, codes[0..linked.languages.len]) |*language, code| {
        if (!std.mem.eql(u8, language.text(), code)) return error.BindingsDiffer;
    }
}
