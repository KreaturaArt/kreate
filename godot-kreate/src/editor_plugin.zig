//! kreate's part of Godot's editor (spec §12.5). Godot starts it as soon as it has the extension:
//! there is no `plugin.cfg` and nothing to enable (SPIKES.md, M0.3).

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const godot = @import("godot");
const editor_calls = @import("editor_calls.zig");
const objects = @import("objects.zig");
const reports = @import("reports.zig");
const settings = @import("settings.zig");
const variants = @import("variants.zig");
const EditorStory = @import("editor_story.zig").EditorStory;
const KreateExportPlugin = @import("export_plugin.zig").KreateExportPlugin;

const EditorDock = godot.class.EditorDock;
const EditorInterface = godot.class.EditorInterface;
const EditorPlugin = godot.class.EditorPlugin;
const InitializationLevel = godot.extension.InitializationLevel;
const Object = godot.class.Object;
const ProjectSettings = godot.class.ProjectSettings;
const Registry = godot.extension.Registry;
const ResourceLoader = godot.class.ResourceLoader;
const String = godot.builtin.String;
const StringName = godot.builtin.StringName;
const Variant = godot.builtin.Variant;

/// The files that Godot's own script editor opens, and its file dock shows.
const extensions = [_][]const u8{ "krt", "ziggy", "ziggy-schema" };

pub const KreateEditorPlugin = struct {
    base: *EditorPlugin,
    allocator: Allocator,
    exporter: ?*KreateExportPlugin = null,
    story: ?*EditorStory = null,
    /// The dock, a script's.
    dock: ?*EditorDock = null,

    pub fn register(registry: *Registry) void {
        const class = registry.createClass(KreateEditorPlugin, registry.allocator, .{
            .name = "KreateEditorPlugin",
            .level = .editor,
        });
        editor_calls.register(class);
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
            registration.registry.removeClass(KreateEditorPlugin);
            registration.registry.removeClass(KreateExportPlugin);
        }
    };

    pub const get_story_folder = editor_calls.get_story_folder;
    pub const get_story_errors = editor_calls.get_story_errors;
    pub const get_story_actors = editor_calls.get_story_actors;
    pub const get_story_answers = editor_calls.get_story_answers;
    pub const get_story_notes = editor_calls.get_story_notes;
    pub const propose_actor = editor_calls.propose_actor;
    pub const begin_trial = editor_calls.begin_trial;
    pub const run_trial = editor_calls.run_trial;

    fn class_name() StringName {
        return .fromComptimeLatin1("KreateEditorPlugin");
    }

    // lint: allow recursion: it calls the allocator's.
    pub fn create(allocator: *Allocator) !*KreateEditorPlugin {
        const plugin = try allocator.create(KreateEditorPlugin);
        plugin.* = .{ .base = .init(), .allocator = allocator.* };
        plugin.base.setInstance(KreateEditorPlugin, plugin);
        return plugin;
    }

    pub fn recreate(allocator: *Allocator, object: *Object) *KreateEditorPlugin {
        const plugin = allocator.create(KreateEditorPlugin) catch @panic("out of memory");
        plugin.* = .{ .base = @ptrCast(object), .allocator = allocator.* };
        plugin.base.setInstance(KreateEditorPlugin, plugin);
        return plugin;
    }

    // lint: allow recursion: it calls the base's and the allocator's.
    pub fn destroy(plugin: *KreateEditorPlugin, allocator: *Allocator) void {
        assert(plugin.story == null and plugin.exporter == null);
        plugin.base.destroy();
        allocator.destroy(plugin);
    }

    pub fn _getPluginName(_: *KreateEditorPlugin) String {
        return .fromLatin1("Kreate");
    }

    pub fn _enterTree(plugin: *KreateEditorPlugin) void {
        assert(plugin.story == null and plugin.exporter == null);
        settings.declare();
        plugin.add_autoload();
        show_files();
        const exporter = KreateExportPlugin.create(&plugin.allocator) catch
            @panic("out of memory");
        plugin.exporter = exporter;
        plugin.base.addExportPlugin(.upcast(exporter));
        const story = plugin.allocator.create(EditorStory) catch @panic("out of memory");
        story.init(plugin.allocator);
        plugin.story = story;
        plugin.add_own_dock();
    }

    pub fn _exitTree(plugin: *KreateEditorPlugin) void {
        if (plugin.dock) |dock| {
            const closed = Object.upcast(dock).call(.fromComptimeLatin1("close_plugins"), .{});
            closed.deinit();
            plugin.base.removeDock(dock);
            dock.queueFree();
        }
        plugin.dock = null;
        if (plugin.exporter) |exporter| {
            plugin.base.removeExportPlugin(.upcast(exporter));
            objects.release(exporter);
        }
        plugin.exporter = null;
        if (plugin.story) |story| {
            story.deinit();
            plugin.allocator.destroy(story);
        }
        plugin.story = null;
    }

    pub fn _process(plugin: *KreateEditorPlugin, seconds: f64) void {
        const story = plugin.story orelse return;
        if (!story.poll(seconds)) return;
        const signal: StringName = .fromComptimeLatin1("story_linked");
        // Nobody listens without a dock.
        _ = Object.upcast(plugin.base).emitRaw(signal, .{});
    }

    /// The dock is a script, as it is all widgets: it asks the plugin for what it shows.
    fn add_own_dock(plugin: *KreateEditorPlugin) void {
        assert(plugin.dock == null);
        var path: String = .fromLatin1("res://addons/kreate/editor/dock.gd");
        defer path.deinit();
        const script = ResourceLoader.load(path, .{}) orelse {
            return reports.failed("the addon has no editor/dock.gd: there is no dock", .{});
        };
        defer objects.let_go(script);
        const made = Object.upcast(script).call(.fromComptimeLatin1("new"), .{plugin.base});
        defer made.deinit();
        const object = made.as(*Object) orelse {
            return reports.failed("editor/dock.gd has errors: there is no dock", .{});
        };
        const dock = EditorDock.downcast(object).?;
        plugin.base.addDock(dock);
        plugin.dock = dock;
    }

    /// The autoload `Kreate`, which Godot writes to `project.godot`: once, so that a project may
    /// have a script of its own there.
    fn add_autoload(plugin: *KreateEditorPlugin) void {
        var setting: String = .fromLatin1("autoload/Kreate");
        defer setting.deinit();
        if (ProjectSettings.hasSetting(setting)) return;
        var name: String = .fromLatin1("Kreate");
        defer name.deinit();
        var path: String = .fromLatin1("res://addons/kreate/kreate.gd");
        defer path.deinit();
        plugin.base.addAutoloadSingleton(name, path);
        // Godot writes the script's UID, and then leaves the script out of an export of selected
        // scenes. Its path works everywhere.
        const by_path = variants.variant_of_text("*res://addons/kreate/kreate.gd");
        defer by_path.deinit();
        ProjectSettings.setSetting(setting, by_path);
        // Godot does so some time later, and not at all when it only imports or exports.
        if (ProjectSettings.save() != .ok) {
            return reports.failed("project.godot can't be written: add the autoload Kreate", .{});
        }
        reports.told("the project has the autoload Kreate now", .{});
    }
};

/// Has the file dock show the story's files and the script editor open them: a setting of the
/// editor's, for all projects of whoever uses it.
fn show_files() void {
    const editor_settings = EditorInterface.getEditorSettings() orelse return;
    defer objects.let_go(editor_settings);
    var name: String = .fromLatin1("docks/filesystem/textfile_extensions");
    defer name.deinit();
    if (!editor_settings.hasSetting(name)) return;
    const value = editor_settings.getSetting(name);
    defer value.deinit();
    var buffer: [variants.text_bytes_max]u8 = undefined;
    const before = variants.text_of(value, &buffer) orelse return;
    var longer_buffer: [variants.text_bytes_max]u8 = undefined;
    var longer: std.Io.Writer = .fixed(&longer_buffer);
    longer.writeAll(before) catch return;
    var missing: u32 = 0;
    for (extensions) |extension| {
        var listed = std.mem.splitScalar(u8, before, ',');
        const found = while (listed.next()) |one| {
            if (std.mem.eql(u8, one, extension)) break true;
        } else false;
        if (found) continue;
        missing += 1;
        longer.print(",{s}", .{extension}) catch return;
    }
    if (missing == 0) return;
    const after = variants.variant_of_text(std.mem.trimStart(u8, longer.buffered(), ","));
    defer after.deinit();
    editor_settings.setSetting(name, after);
    reports.told("Godot's editor shows the files of a story now, as text files", .{});
}
