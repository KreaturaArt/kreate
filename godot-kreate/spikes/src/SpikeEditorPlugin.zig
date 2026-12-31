//! M0.3, plan C: the editor's plugin in Zig, which Godot starts without a 'plugin.gd'.
const SpikeEditorPlugin = @This();

const std = @import("std");
const Allocator = std.mem.Allocator;
const godot = @import("godot");
const InitializationLevel = godot.extension.InitializationLevel;
const Registry = godot.extension.Registry;
const EditorDock = godot.class.EditorDock;
const EditorPlugin = godot.class.EditorPlugin;
const Label = godot.class.Label;
const Object = godot.class.Object;
const ProjectSettings = godot.class.ProjectSettings;
const String = godot.builtin.String;
const StringName = godot.builtin.StringName;

const SpikeUnitImporter = @import("SpikeUnitImporter.zig");

base: *EditorPlugin,
allocator: Allocator,
importer: ?*SpikeUnitImporter = null,
dock: ?*EditorDock = null,

pub fn register(registry: *Registry) void {
    registry.addClass(SpikeEditorPlugin, registry.allocator, .{ .level = .editor });
    // After the classes of a level its callbacks run: Godot knows the class by then.
    registry.addCallbacks(Registration, .{ .registry = registry }, .auto);
}

/// Hands Godot the plugin's class, and takes it back.
const Registration = struct {
    registry: *Registry,

    pub fn enter(_: *Registration, level: InitializationLevel) void {
        if (level != .editor) return;
        godot.raw.editorAddPlugin(@ptrCast(&class_name()));
    }

    pub fn exit(registration: *Registration, level: InitializationLevel) void {
        if (level != .editor) return;
        godot.raw.editorRemovePlugin(@ptrCast(&class_name()));
        registration.registry.removeClass(SpikeEditorPlugin);
        registration.registry.removeClass(SpikeUnitImporter);
    }
};

fn class_name() StringName {
    return .fromType(SpikeEditorPlugin);
}

pub fn create(allocator: *Allocator) !*SpikeEditorPlugin {
    const plugin = try allocator.create(SpikeEditorPlugin);
    plugin.* = .{ .base = .init(), .allocator = allocator.* };
    plugin.base.setInstance(SpikeEditorPlugin, plugin);
    return plugin;
}

pub fn recreate(allocator: *Allocator, object: *Object) *SpikeEditorPlugin {
    const plugin = allocator.create(SpikeEditorPlugin) catch @panic("out of memory");
    plugin.* = .{ .base = @ptrCast(object), .allocator = allocator.* };
    plugin.base.setInstance(SpikeEditorPlugin, plugin);
    return plugin;
}

pub fn destroy(plugin: *SpikeEditorPlugin, allocator: *Allocator) void {
    plugin.base.destroy();
    allocator.destroy(plugin);
}

pub fn _getPluginName(_: *SpikeEditorPlugin) String {
    return .fromLatin1("Kreate (spike)");
}

pub fn _enterTree(plugin: *SpikeEditorPlugin) void {
    std.debug.print("editor plugin enters\n", .{});
    const importer = SpikeUnitImporter.create(&plugin.allocator) catch @panic("out of memory");
    plugin.importer = importer;
    plugin.base.addImportPlugin(.upcast(importer), .{});

    const dock: *EditorDock = .init();
    plugin.dock = dock;
    dock.setTitle(.fromLatin1("Kreate"));
    dock.setLayoutKey(.fromLatin1("kreate_spike"));
    dock.setDefaultSlot(.dock_slot_right_ul);
    const label: *Label = .init();
    label.setText(.fromLatin1("The dock of kreate's spikes"));
    dock.addChild(.upcast(label), .{});
    plugin.base.addDock(dock);

    // It is written to project.godot, so the next start finds it there.
    if (!ProjectSettings.hasSetting(.fromLatin1("autoload/SpikeHost"))) {
        const path = "res://addons/spikes/host.tscn";
        plugin.base.addAutoloadSingleton(.fromLatin1("SpikeHost"), .fromLatin1(path));
    }
}

pub fn _exitTree(plugin: *SpikeEditorPlugin) void {
    std.debug.print("editor plugin leaves\n", .{});
    if (plugin.dock) |dock| {
        plugin.base.removeDock(dock);
        dock.queueFree();
    }
    if (plugin.importer) |importer| {
        plugin.base.removeImportPlugin(.upcast(importer));
        if (importer.base.unreference()) importer.destroy(&plugin.allocator);
    }
    plugin.dock = null;
    plugin.importer = null;
}
