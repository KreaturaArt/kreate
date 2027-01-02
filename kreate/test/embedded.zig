//! The bundle that `kreate.addStory` embeds in a story's module (spec §11.4.2), loaded, for the
//! cores of these tests.

const std = @import("std");
const kreate = @import("kreate");

const alignment = std.mem.Alignment.fromByteUnits(kreate.alignment_max);

/// The story of the module `story` with its languages.
pub fn load(arena: std.mem.Allocator, comptime story: type) !*const kreate.Bundle {
    const bytes = comptime story.bundle();
    const size: usize = @intCast(try kreate.Bundle.memory_bytes(bytes, null));
    const bundle = try arena.create(kreate.Bundle);
    bundle.* = try kreate.Bundle.load_trusted(bytes, try arena.alignedAlloc(u8, alignment, size));
    return bundle;
}
