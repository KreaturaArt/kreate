//! The spikes' extension: gdzig calls 'register' when Godot loads the library.
const godot = @import("godot");
const Registry = godot.extension.Registry;

const SpikeNode = @import("SpikeNode.zig");
const SpikeUnit = @import("SpikeUnit.zig");
const SpikeUnitImporter = @import("SpikeUnitImporter.zig");

pub fn register(registry: *Registry) void {
    registry.addModule(SpikeNode);
    registry.addModule(SpikeUnit);
    registry.addModule(SpikeUnitImporter);
}

pub fn unregister(registry: *Registry) void {
    registry.removeModule(SpikeUnit);
    registry.removeModule(SpikeNode);
}
