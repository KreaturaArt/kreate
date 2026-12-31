//! The life of the plugin's own reference-counted objects, and its holds on Godot's.

const std = @import("std");
const assert = std.debug.assert;

/// A new object of class `T`, held once, by the caller: `release` gives the hold up.
pub fn make(comptime T: type, allocator: *std.mem.Allocator) *T {
    const object = T.create(allocator) catch @panic("out of memory");
    // Since Godot 4.7 a class's `create` claims the first hold for whoever asked, as gdzig's
    // `init` of the base does.
    assert(object.base.getReferenceCount() == 1);
    return object;
}

/// Gives up the hold on one of Godot's own objects that a call of the engine returned.
pub fn let_go(object: anytype) void {
    assert(object.getReferenceCount() > 0);
    if (object.unreference()) object.destroy();
}

/// Gives up one hold on `object`, which goes with the last one.
pub fn release(object: anytype) void {
    assert(object.base.getReferenceCount() > 0);
    // `base.destroy` alone would free Godot's half of it and leave ours.
    if (object.base.unreference()) object.destroy(&object.allocator);
}
