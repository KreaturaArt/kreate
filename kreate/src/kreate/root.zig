//! kreate for a host: plays a linked story (spec §8, §11.3). A Zig core imports this module
//! as `kreate` and makes a `Story` from a linked story. So far a new story state, its
//! variables at their starting values (M4.1.1), and the environment that evaluates code on
//! it (M4.1.2).

const compiler = @import("compiler");

pub const Story = @import("story.zig").Story;
pub const Host = @import("host.zig").Host;
pub const Linked = compiler.story_linked.Linked;
pub const state = @import("state.zig");
pub const environment = @import("environment.zig");
pub const places = @import("places.zig");
pub const streams = @import("streams.zig");
pub const output = @import("output.zig");

test {
    _ = state;
    _ = environment;
    _ = places;
    _ = streams;
    _ = output;
    _ = @import("story.zig");
    _ = @import("story_test.zig");
    _ = @import("environment_test.zig");
    _ = @import("output_test.zig");
}
