//! The languages of a Zig core's story (spec §10.5, §11.3.3): `Language`, an enum of the
//! codes in the manifest, the source language first. The bundle that the core gives has the
//! pack of each other one.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const languages = @import("languages.zig");

const Linked = compiler.story_linked.Linked;

/// Whether the languages of `linked` are `codes`, in the same order.
pub fn check(linked: *const Linked, codes: []const [:0]const u8) error{BindingsDiffer}!void {
    assert(codes.len > 0);
    if (!std.mem.eql(u8, languages.source_code(linked), codes[0])) return error.BindingsDiffer;
    if (@max(1, linked.languages.len) != codes.len) return error.BindingsDiffer;
    for (linked.languages, codes[0..linked.languages.len]) |*language, code| {
        if (!std.mem.eql(u8, language.text(), code)) return error.BindingsDiffer;
    }
}
