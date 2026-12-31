//! The spikes' extension: gdzig calls 'register' when Godot loads the library.
const godot = @import("godot");
const Registry = godot.extension.Registry;

const SpikeNode = @import("SpikeNode.zig");

pub fn register(registry: *Registry) void {
    registry.addModule(SpikeNode);
}

pub fn unregister(registry: *Registry) void {
    registry.removeModule(SpikeNode);
}
