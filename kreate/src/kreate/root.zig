//! kreate for a host: plays a linked story (spec §8, §11.3). A Zig core imports this module
//! as `kreate` and makes a `Story` from a linked story. So far a new story state, its
//! variables at their starting values (M4.1.1).

const compiler = @import("compiler");

pub const Story = @import("story.zig").Story;
pub const Linked = compiler.story_linked.Linked;
pub const state = @import("state.zig");

test {
    _ = state;
    _ = @import("story.zig");
    _ = @import("story_test.zig");
}
