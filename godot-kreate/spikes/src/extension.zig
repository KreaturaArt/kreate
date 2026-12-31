//! The spikes' extension: gdzig calls 'register' when Godot loads the library.
const godot = @import("godot");
const Registry = godot.extension.Registry;

const SpikeDirector = @import("SpikeDirector.zig");
const SpikeEditorPlugin = @import("SpikeEditorPlugin.zig");
const SpikeNode = @import("SpikeNode.zig");
const SpikeUnit = @import("SpikeUnit.zig");
const SpikeUnitImporter = @import("SpikeUnitImporter.zig");

pub fn register(registry: *Registry) void {
    registry.addModule(SpikeNode);
    registry.addModule(SpikeUnit);
    registry.addModule(SpikeDirector);
    registry.addModule(SpikeUnitImporter);
    registry.addModule(SpikeEditorPlugin);
}

pub fn unregister(registry: *Registry) void {
    registry.removeModule(SpikeDirector);
    registry.removeModule(SpikeUnit);
    registry.removeModule(SpikeNode);
}
