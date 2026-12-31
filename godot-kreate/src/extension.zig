//! kreate's extension for Godot: gdzig calls `register` when Godot loads the library.

const godot = @import("godot");
const Registry = godot.extension.Registry;
const KreateDirector = @import("director.zig").KreateDirector;
const KreateEditorPlugin = @import("editor_plugin.zig").KreateEditorPlugin;
const KreateExportPlugin = @import("export_plugin.zig").KreateExportPlugin;
const KreateLine = @import("kreate_line.zig").KreateLine;
const KreateOption = @import("kreate_option.zig").KreateOption;

pub fn register(registry: *Registry) void {
    registry.addModule(KreateLine);
    registry.addModule(KreateOption);
    registry.addModule(KreateDirector);
    // Of the editor alone; they go with it.
    registry.addModule(KreateExportPlugin);
    registry.addModule(KreateEditorPlugin);
}

pub fn unregister(registry: *Registry) void {
    registry.removeModule(KreateDirector);
    registry.removeModule(KreateOption);
    registry.removeModule(KreateLine);
}
